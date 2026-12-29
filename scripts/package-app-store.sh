#!/bin/bash
# Keep the sandboxed Mac App Store build separate from Developer ID downloads.
set -euo pipefail
if [[ ${GITHUB_ACTIONS:-} == true || ${CI:-} == true ]]; then
    echo "App Store signing requires the local release Mac." >&2
    exit 1
fi
# Override with a Mac App Store distribution profile for com.st.mdvu.
profile=${APP_STORE_PROFILE:-"$HOME/.appstoreconnect/mdvu/MacAppStore.provisionprofile"}
[[ "$profile" = /* ]] || profile="$PWD/$profile"
cd "$(dirname "$0")/.."
: "${APP_STORE_IDENTITY:?Set the Apple Distribution certificate fingerprint}"
: "${APP_STORE_INSTALLER:?Set the Mac Installer Distribution certificate fingerprint}"
build=${APP_STORE_BUILD:-1}
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid build number" >&2; exit 1; }
if [[ ! -f "$profile" || ! -r "$profile" ]]; then
    echo "Missing Mac App Store profile at $profile. Set APP_STORE_PROFILE to its path." >&2
    exit 1
fi
out="$PWD/dist/app-store"
mkdir -p "$out"
# Serialize publication to this checkout's Store output directory.
lock="$out/.packaging"
mkdir "$lock" || { echo "Another Store build holds $lock." >&2; exit 1; }
trap 'rmdir "$lock"' EXIT
stage=$(mktemp -d "$out/.stage.XXXXXX")
trap 'rm -rf "$stage"; rmdir "$lock"' EXIT
# Validate the exact copy that will be signed before starting the Universal build.
cp "$profile" "$stage/embedded.provisionprofile"
security cms -D -i "$stage/embedded.provisionprofile" -o "$stage/profile.plist"
python3 - "$stage" "$APP_STORE_IDENTITY" <<'PY'
import datetime
import hashlib
import plistlib
import sys
from pathlib import Path

stage = Path(sys.argv[1])
profile = plistlib.loads((stage / "profile.plist").read_bytes())
allowed = profile["Entitlements"]
if ("OSX" not in profile["Platform"] or "ProvisionedDevices" in profile
        or profile.get("ProvisionsAllDevices") or allowed.get("com.apple.security.get-task-allow")):
    sys.exit("APP_STORE_PROFILE must be a Mac App Store distribution profile")
if profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
    sys.exit("APP_STORE_PROFILE has expired")
if not any(hashlib.sha1(cert).hexdigest() == sys.argv[2].lower() for cert in profile["DeveloperCertificates"]):
    sys.exit("APP_STORE_PROFILE does not include the APP_STORE_IDENTITY certificate")

macos = Path("packaging/macos")
bundle = plistlib.loads((macos / "Info.plist").read_bytes())["CFBundleIdentifier"]
app_id = allowed["com.apple.application-identifier"]
team = allowed["com.apple.developer.team-identifier"]
if team not in profile["TeamIdentifier"] or app_id not in {
        f"{prefix}.{bundle}" for prefix in profile["ApplicationIdentifierPrefix"]}:
    sys.exit(f"APP_STORE_PROFILE does not match the team and bundle ID for {bundle}")

# Keep the sandbox policy. Never copy the profile's entire entitlement allowlist.
entitlements = plistlib.loads((macos / "AppStore.entitlements").read_bytes())
entitlements["com.apple.application-identifier"] = app_id
entitlements["com.apple.developer.team-identifier"] = team
(stage / "AppStore.entitlements").write_bytes(plistlib.dumps(entitlements))
PY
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
install -m 644 "$stage/embedded.provisionprofile" "$app/Contents/embedded.provisionprofile"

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
# Only the staged bundle must be readable after installation, even under umask 077.
chmod -R a+rX "$app"
umask 022
codesign --force --sign "$APP_STORE_IDENTITY" "$app/Contents/Frameworks/libmdvu_core.dylib"
codesign --force --sign "$APP_STORE_IDENTITY" --entitlements "$stage/AppStore.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
productbuild --component "$app" /Applications --sign "$APP_STORE_INSTALLER" "$pkg"
pkgutil --check-signature "$pkg"
pkgutil --expand-full "$pkg" "$stage/expanded"
payload="$stage/expanded/com.st.mdvu.pkg/Payload/mdvu.app"
codesign --verify --deep --strict --all-architectures "$payload"
test -z "$(find "$payload" ! -perm -004 -print)"
cmp "$stage/embedded.provisionprofile" "$payload/Contents/embedded.provisionprofile"
test "$(plutil -extract CFBundleShortVersionString raw "$payload/Contents/Info.plist")" = "$version"
test "$(plutil -extract CFBundleVersion raw "$payload/Contents/Info.plist")" = "$build"
diff -qr "$app" "$payload"
mv "$pkg" "$out/"
echo "Verified installer: $out/$(basename "$pkg")"
