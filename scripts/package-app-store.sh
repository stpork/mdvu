#!/bin/bash
# Keep the sandboxed Mac App Store build separate from Developer ID downloads.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APP_STORE_IDENTITY:?Set the Apple Distribution certificate fingerprint}"
: "${APP_STORE_INSTALLER:?Set the Mac Installer Distribution certificate fingerprint}"
version=$(tr -d '[:space:]' < version.txt)
build=${APP_STORE_BUILD:-1}
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid build number" >&2; exit 1; }
out="$PWD/dist/app-store"
app="$out/mdvu.app"
pkg="$out/mdvu-$version-$build.pkg"
mkdir -p "$out"
make universal APP="$app"

info="$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$info"
plutil -insert MDVuStoreBuild -bool YES "$info"
plutil -insert LSApplicationCategoryType -string public.app-category.productivity "$info"
plutil -insert CFBundleDisplayName -string MDVu "$info"
cp packaging/macos/PrivacyInfo.xcprivacy "$app/Contents/Resources/"

icons=$(mktemp -d "$PWD/.build/store-icons.XXXXXX")
trap 'rm -rf "$icons"' EXIT
mkdir "$icons/mdvu.iconset"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" packaging/assets/AppIcon-512.png \
            --out "$icons/mdvu.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$icons/mdvu.iconset" -o "$app/Contents/Resources/mdvu.icns"
codesign --force --sign "$APP_STORE_IDENTITY" "$app/Contents/Frameworks/libmdvu_core.dylib"
codesign --force --sign "$APP_STORE_IDENTITY" --entitlements packaging/macos/AppStore.entitlements "$app"
codesign --verify --deep --strict --verbose=2 "$app"
productbuild --component "$app" /Applications --sign "$APP_STORE_INSTALLER" "$pkg"
pkgutil --check-signature "$pkg"
