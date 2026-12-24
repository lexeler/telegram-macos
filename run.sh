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
# The old SDK never closes its sessions, so one program can only handle a part of the cards before it runs out of open files.
total=${2:-5000} seed=${SEED:-1} part=${PART:-100}
[ "$(ulimit -n)" = unlimited ] || [ "$(ulimit -n)" -ge 1024 ] || ulimit -n 1024 2>/dev/null || part=40
done=0 failed=0
while [ "$done" -lt "$total" ]; do
    count=$((total - done < part ? total - done : part))
    SEED=$((seed * 100000 + done)) python3 "$here/compare.py" "$build/old-token" "$build/new-token" "$count" ${options[@]+"${options[@]}"} > "$build/part" || { cat "$build/part"; failed=1; }
    cat "$build/part" >> "$build/all"
    done=$((done + count))
done
python3 - "$build/all" <<'END'
import ast, collections, re, sys
cards, different, answers = 0, collections.Counter(), collections.Counter()
for line in open(sys.argv[1]):
    match = re.match(r"(\d+) cards; different: (\{.*?\}) ; answers: (\{.*\})$", line)
    if match:
        cards += int(match[1]); different.update(ast.literal_eval(match[2])); answers.update(ast.literal_eval(match[3]))
print("Total:", cards, "cards; different:", dict(different), "; answers:", dict(answers))
END
exit $failed
