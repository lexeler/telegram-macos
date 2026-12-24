#!/bin/bash
# bash run.sh <telegram-macos checkout> [cards]
# Builds the old Stripe client (from BASE) and the new StripeToken.swift (from the checkout), sends the same random test cards
# with both to a server on 127.0.0.1 and compares the requests and the results. Nothing goes to Stripe.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$1" && pwd)
BASE=${BASE:-13b6eb03}
build=$(mktemp -d)
trap 'rm -rf "${build:?}"' EXIT
git -C "$repo" archive "$BASE" submodules/Stripe | tar -x -C "$build"
S=$build/submodules/Stripe
includes=(-I"$S/PublicHeaders" -I"$S/PublicHeaders/Stripe" -I"$S/Sources")
if [ "$(uname)" = Darwin ]; then
    xcrun clang -w -O1 -fobjc-arc "${includes[@]}" "$here/old.m" "$S"/Sources/*.m -framework Cocoa -framework PassKit -o "$build/old-token"
    xcrun swiftc -O "$here/main.swift" "$repo/packages/StarsUI/Sources/StripeTokens/StripeToken.swift" -o "$build/new-token"
    options=(--same-system)
else
    set +u; . /usr/GNUstep/System/Library/Makefiles/GNUstep.sh; set -u
    names=(STPAPIClient STPAPIPostRequest STPFormEncoder STPCardParams StripeError STPToken STPCard STPCardValidator STPBINRange STPBankAccount STPBankAccountParams
           STPPaymentConfiguration NSDictionary+Stripe NSString+Stripe NSString+Stripe_CardBrands STPDispatchFunctions)
    clang -w -O1 $(gnustep-config --objc-flags | sed 's/-Wall//; s/-MMD -MP//') -fobjc-arc -fblocks -I"$here/stubs" -include "$here/stubs/prefix.h" "${includes[@]}" \
        "$here/old.m" "$here/stubs/stubs.m" $(printf "$S/Sources/%s.m " "${names[@]}") -fuse-ld=gold $(gnustep-config --base-libs) -ldispatch -lBlocksRuntime -o "$build/old-token"
    swiftc -O "$here/main.swift" "$repo/packages/StarsUI/Sources/StripeTokens/StripeToken.swift" -o "$build/new-token"
    options=()
fi
python3 "$here/compare.py" "$build/old-token" "$build/new-token" "${2:-5000}" ${options[@]+"${options[@]}"}
