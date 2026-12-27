#!/bin/bash
# Keep the sandboxed Mac App Store build separate from Developer ID downloads.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APP_STORE_IDENTITY:?Set the Apple Distribution certificate fingerprint}"
: "${APP_STORE_INSTALLER:?Set the Mac Installer Distribution certificate fingerprint}"
build=${APP_STORE_BUILD:-1}
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid build number" >&2; exit 1; }
out="$PWD/dist/app-store"
mkdir -p "$out"
# Serialize publication to this checkout's Store output directory.
lock="$out/.packaging"
mkdir "$lock" || { echo "Another Store build holds $lock." >&2; exit 1; }
trap 'rmdir "$lock"' EXIT
stage=$(mktemp -d "$out/.stage.XXXXXX")
trap 'rm -rf "$stage"; rmdir "$lock"' EXIT
# The ordinary Universal build writes SwiftPM, Cargo and lipo outputs under
# its project root. Give this invocation a private root, including its inputs.
mkdir "$stage/mdvu"
cp -R Makefile Package.swift Cargo.toml Cargo.lock version.txt src assets scripts packaging tests "$stage/mdvu/"
cd "$stage/mdvu"
version=$(tr -d '[:space:]' < version.txt)
app="$PWD/dist/mdvu.app"
pkg="$stage/mdvu-$version-$build.pkg"
make universal

info="$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$info"
plutil -insert MDVuStoreBuild -bool YES "$info"
plutil -insert LSApplicationCategoryType -string public.app-category.productivity "$info"
plutil -insert CFBundleDisplayName -string MDVu "$info"
cp packaging/macos/PrivacyInfo.xcprivacy "$app/Contents/Resources/"

icons="$stage"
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
pkgutil --expand-full "$pkg" "$stage/expanded"
payload="$stage/expanded/com.st.mdvu.pkg/Payload/mdvu.app"
codesign --verify --deep --strict "$payload"
test "$(plutil -extract CFBundleShortVersionString raw "$payload/Contents/Info.plist")" = "$version"
test "$(plutil -extract CFBundleVersion raw "$payload/Contents/Info.plist")" = "$build"
diff -qr "$app" "$payload"
mv "$pkg" "$out/"
echo "Verified installer: $out/$(basename "$pkg")"
