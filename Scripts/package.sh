#!/bin/bash
# Builds dist/Siphon.dmg, a universal release build.
#
#   Scripts/package.sh                         signs for this Mac only
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=name Scripts/package.sh
#                                              signs and notarises for everyone
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
identity="${SIGN_IDENTITY:--}"
limit_mb=10 # Siphon should stay small. Fail loudly if it stops being so.

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Both architectures build at once, each in its own folder.
pids=()
for arch in arm64 x86_64; do
  swift build -c release --product Siphon --triple "$arch-apple-macosx15.0" \
    --scratch-path ".build/release-$arch" -Xswiftc -Osize > "$work/$arch.log" 2>&1 &
  pids+=($!)
done
for pid in "${pids[@]}"; do
  wait "$pid" || { grep -h "error" "$work"/*.log >&2; exit 1; }
done

app="$work/image/Siphon.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist
binaries=()
for arch in arm64 x86_64; do
  binaries+=("$(source Scripts/env.sh; swift build -c release --triple "$arch-apple-macosx15.0" --scratch-path ".build/release-$arch" --show-bin-path)/Siphon")
done
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Siphon"
strip -rSTx "$app/Contents/MacOS/Siphon"
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp Packaging/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

options=(--force --options runtime --entitlements Packaging/Siphon.entitlements --sign "$identity")
[[ "$identity" != "-" ]] && options+=(--timestamp)
codesign "${options[@]}" "$app"
codesign --verify --strict "$app"

size_kb="$(du -sk "$app" | cut -f1)"
if (( size_kb > limit_mb * 1024 )); then echo "Siphon.app is ${size_kb} KB, over the ${limit_mb} MB limit." >&2; exit 1; fi

ln -s /Applications "$work/image/Applications"
rm -f dist/Siphon.dmg
hdiutil create -quiet -volname Siphon -srcfolder "$work/image" -fs HFS+ -format ULFO dist/Siphon.dmg
if [[ "$identity" != "-" ]]; then
  codesign --sign "$identity" --timestamp dist/Siphon.dmg
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit dist/Siphon.dmg --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple dist/Siphon.dmg
  fi
fi
echo "dist/Siphon.dmg: $(du -k dist/Siphon.dmg | cut -f1) KB, app: ${size_kb} KB"
