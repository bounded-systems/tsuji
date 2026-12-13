#!/bin/sh
# build-app.sh [--apply]: put Tsuji.app (systems.bounded.tsuji) at ~/Applications/Tsuji.app (or at the full .app path in $TSUJI_APP).
# Dry by default: says what it would do and changes nothing. With --apply it builds the flake's package (nice 10, two jobs),
# copies the bundle out of the store, stamps it, signs it, moves it into place and registers it with LaunchServices.
#
#   sh app/build-app.sh                                     dry run
#   sh app/build-app.sh --apply                             ad hoc signed (the default: tsuji holds no TCC grant)
#   CODESIGN_IDENTITY="Developer ID Application: …" sh app/build-app.sh --apply
#
# Signing: LaunchServices keys the web handler on the bundle id, not the signature, and tsuji asks for no privacy grant, so an ad hoc
# signature is enough. A Developer ID build gets hardened runtime and a timestamp.
#
# It does not make tsuji the default browser. That is one more step, which macOS confirms with its own prompt:
#   ~/Applications/Tsuji.app/Contents/MacOS/tsuji --make-default
set -e
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
app="${TSUJI_APP:-$HOME/Applications/Tsuji.app}"
identity="${CODESIGN_IDENTITY:--}"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

case "${1:-}" in
  --apply) ;;
  "")
    echo "build-app: dry run, nothing changed. With --apply it would:"
    echo "  build   nix build $root#tsuji (nice 10, --max-jobs 2 --cores 2)"
    echo "  install $app (replacing what is there: $([ -e "$app" ] && echo yes || echo nothing))"
    echo "  sign    $([ "$identity" = - ] && echo "ad hoc" || echo "$identity")"
    echo "  register it with LaunchServices ($lsregister -f)"
    echo "sh $0 --apply"
    exit 0 ;;
  *) echo "build-app: unknown argument $1 (only --apply)" >&2; exit 2 ;;
esac

command -v nix >/dev/null || { echo "build-app: needs nix" >&2; exit 1; }
if [ "$identity" != "-" ] && ! security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$identity\""; then
  echo "build-app: signing identity not in this keychain: $identity" >&2; exit 1
fi

out=$(nice -n 10 nix build "$root#tsuji" --no-link --print-out-paths --max-jobs 2 --cores 2)
[ -d "$out/Applications/Tsuji.app" ] || { echo "build-app: $out has no Applications/Tsuji.app" >&2; exit 1; }

stage="$app.building"
rm -rf "$stage"
mkdir -p "$(dirname "$app")"
cp -R "$out/Applications/Tsuji.app" "$stage"
chmod -R u+w "$stage"
rev="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo norev)$(git -C "$root" diff --quiet HEAD 2>/dev/null || echo +dirty)"
stamp="$rev $(date -u +%Y-%m-%dT%H:%M:%SZ)"
/usr/libexec/PlistBuddy -c "Set :TsujiBuild $stamp" "$stage/Contents/Info.plist"

if [ "$identity" = "-" ]; then
  codesign --force --sign - --identifier systems.bounded.tsuji "$stage"
else
  codesign --force --options runtime --timestamp --sign "$identity" --identifier systems.bounded.tsuji "$stage"
fi
codesign --verify --strict "$stage"
rm -rf "$app"
mv "$stage" "$app"
"$lsregister" -f "$app"
echo "built: $app ($stamp; signed: $identity)"
echo "to make it the web handler (macOS asks first): $app/Contents/MacOS/tsuji --make-default"
