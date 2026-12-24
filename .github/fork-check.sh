# os: macos-15-intel
# commit: adec0e8195ddd130c44b9f4d18425964b14ffe8c
# Builds the Mac packages of a telegram-macos branch from public sources, without linking and without the native libraries.
# Second start: the first machine never came.
# Copy to out/ci/telegram-macos-<branch>.sh, then set the commit above and the packages here.
PACKAGES="StatisticsUI TelegramCoreBackend ChatUI"
set -uo pipefail
root=$PWD out=${RUNNER_TEMP:-/tmp}/packages
mkdir -p "$out"
say() { printf '\n=== %s (%s s)\n' "$*" "$SECONDS"; }
die() { say "STOP: $*"; exit 1; }
hide() { sed -e "s#$root/##g" -e "s#$HOME#~#g"; }
retry() { for n in 1 2 3; do "$@" && return; sleep $((n * 10)); done; return 1; }
hub() { git -c url.https://github.com/.insteadOf=git@github.com: "$@"; }

for xcode in $(ls -d /Applications/Xcode_2*.app 2>/dev/null | sort -t_ -k2 -V -r); do
    export DEVELOPER_DIR=$xcode/Contents/Developer
    xcrun --sdk macosx --show-sdk-version >/dev/null 2>&1 && break
done
sw_vers -productVersion; uname -m; xcodebuild -version; swift --version 2>&1 | head -1

say sources
ios=submodules/telegram-ios
rm -rf "$ios"
retry git clone -q --filter=blob:none --depth 1 --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git "$ios" || die telegram-ios
retry hub submodule update -q --init --depth 1 --jobs 6 -- packages/Loom tools/agent-harness submodules/tgcalls submodules/regex submodules/tlottie submodules/tinyasr third-party/twidget third-party/widget-sandbox || die submodules
(cd "$ios" && retry hub submodule update -q --init --depth 1 --jobs 4 -- third-party/wallet-engine/wallet-engine) || die "submodules of telegram-ios"
rm -rf "$ios/submodules/RingBuffer" && ln -s ../../../packages/RingBuffer "$ios/submodules/RingBuffer"
git -C "$ios" log -1 --format='telegram-ios %h'

say generated files
for name in telegram-api flat-serialization lean-sync-core; do
    python3 "scripts/prepare-$name.py" > "$out/$name.log" 2>&1 || { tail -20 "$out/$name.log" | hide; die "prepare-$name"; }
done
# A newer compiler has warnings that the pinned one does not.
sed -i '' 's/"-warnings-as-errors"/"-suppress-warnings"/' "$ios/submodules/TelegramCore/Package.swift"

say "native libraries"
# These C targets call libraries that take an hour to build. Their public headers need none of them, so an empty source stands in.
# If the branch changes C code of one of them, this script does not check that code.
stub() {
    echo "int loom_ci_$2;" > "$1/${3:-.}/loom-ci-stub.c"
    printf '\nfor target in package.targets where target.name == "%s" {\n    target.exclude = []\n    target.sources = ["loom-ci-stub.c"]\n}\n' "$2" >> "$1/Package.swift"
}
stub submodules/tgcalls TgVoipWebrtc
stub submodules/libwebp libwebp
stub submodules/Mozjpeg Mozjpeg
stub "$ios/submodules/OpenSSLEncryptionProvider" OpenSSLEncryption
stub "$ios/submodules/OpusBinding" OpusBinding
stub "$ios/submodules/FFMpegBinding" FFMpegBinding
stub "$ios/submodules/WalletBackupCrypto" WalletBackupCrypto
stub "$ios/third-party/td/TdBinding" TdBinding
stub packages/ImageDecodeXPC ImageDecodeWebPNative Sources/ImageDecodeWebPNative
stub packages/MediaDecodeXPC MediaDecodeSession Sources/MediaDecodeSession
stub packages/MediaDecodeXPC MediaDecodeFFmpeg Sources/MediaDecodeFFmpeg

# The wallet engine is a Rust library. Its Swift bindings are generated, an empty library stands in for the rest.
case " $PACKAGES " in *" TelegramCoreBackend "* | *" ChatUI "* | *" ChatListUI "*)
    say "wallet bindings"
    source=$ios/third-party/wallet-engine/wallet-engine package=packages/WalletEngine tool=core-xprojects/wallet-engine/wallet-engine
    (cd "$source" && cargo run --manifest-path xtask/Cargo.toml --locked -- bindings swift) > "$out/cargo.log" 2>&1 || { tail -20 "$out/cargo.log" | hide; echo "no bindings: packages with the wallet will fail"; }
    mkdir -p "$out/wallet/headers" "$package/Sources/WalletEngineFFI"
    cp "$source"/bindings/swift/Sources/wallet_engineFFI/{wallet_engineFFI.h,module.modulemap} "$out/wallet/headers/"
    cp "$source/bindings/swift/Sources/WalletEngineFFI/WalletEngineFFI.swift" "$out/wallet/full.swift"
    python3 -I "$tool/apply-ffi-availability.py" "$tool/ffi-availability.txt" "$out/wallet/full.swift" 2>&1 | tail -3
    python3 -I "$tool/prune-ffi.py" "$tool/ffi-allowlist.txt" "$out/wallet/full.swift" > "$package/Sources/WalletEngineFFI/WalletEngineFFI.swift"
    echo 'int wallet_engine_is_not_built;' > "$out/wallet/empty.c"
    clang -arch arm64 -arch x86_64 -c "$out/wallet/empty.c" -o "$out/wallet/empty.o" && libtool -static "$out/wallet/empty.o" -o "$out/wallet/libwallet_engine.a"
    rm -rf "$package/wallet_engineFFI.xcframework"
    xcodebuild -create-xcframework -library "$out/wallet/libwallet_engine.a" -headers "$out/wallet/headers" -output "$package/wallet_engineFFI.xcframework" | hide
    ;;
esac

failed=""
for package in $PACKAGES; do
    say "build $package"
    log=$out/$package.log
    perl -e 'alarm shift; exec @ARGV' "${LIMIT:-2400}" swift build --build-system native --package-path "packages/$package" --scratch-path "$out/build" --target "$package" > "$log" 2>&1
    code=$?
    if [ $code = 0 ]; then echo "OK $package"; continue; fi
    failed="$failed $package"
    echo "FAILED $package"
    grep -E "(^|[^-])error:" "$log" | sort -u | cut -c1-400 | head -40 | hide
    tail -8 "$log" | cut -c1-400 | hide
done
say done
[ -z "$failed" ] || die "failed:$failed"
