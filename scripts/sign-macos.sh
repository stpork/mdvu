#!/bin/bash
# Finish a tested build. No credentials are needed in the build or test jobs.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
project=mdvu
name=mdvu
out="$PWD/dist/signed"
stage="$out/.notary"
credentials=$(mktemp -d)
cleanup() {
    if [[ -f "$credentials/signing.keychain-db" ]]; then
        security delete-keychain "$credentials/signing.keychain-db" || true
    fi
    rm -rf "$credentials"
}
trap cleanup EXIT

if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    [[ $GITHUB_REPOSITORY == "stpork/$project" && $GITHUB_REF == refs/tags/v* ]]
    kc="$credentials/signing.keychain-db"
    password=$(openssl rand -hex 32)
    security create-keychain -p "$password" "$kc"
    security set-keychain-settings -lut 7200 "$kc"
    security unlock-keychain -p "$password" "$kc"
    printf %s "${MACOS_CERTIFICATE_BASE64:?}" | base64 -D > "$credentials/developer.p12"
    security import "$credentials/developer.p12" -k "$kc" -P "${MACOS_CERTIFICATE_PASSWORD:?}" -T /usr/bin/codesign
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$kc" >/dev/null
    security list-keychains -d user -s "$kc"
    identity=${MACOS_SIGN_IDENTITY:?}
    MACOS_KEYCHAIN="$kc"
    printf %s "${ASC_PRIVATE_KEY_BASE64:?}" | base64 -D > "$credentials/key.p8"
    auth=(--key "$credentials/key.p8" --key-id "${ASC_KEY_ID:?}" --issuer "${ASC_ISSUER_ID:?}")
    unset MACOS_CERTIFICATE_BASE64 MACOS_CERTIFICATE_PASSWORD ASC_PRIVATE_KEY_BASE64
else
    identity=${MACOS_SIGN_IDENTITY:-$(cat "$HOME/.appstoreconnect/$project/signing-identity")}
    auth=(--keychain-profile "${NOTARY_PROFILE:-$project-notary}")
fi
[[ $identity =~ ^[0-9A-Fa-f]{40}$ ]] || { echo "Expected the project certificate fingerprint" >&2; exit 1; }
security find-identity -v -p codesigning | grep -F "$identity" | grep -F 'Developer ID Application:'

sign() {
    if [[ -n ${MACOS_KEYCHAIN:-} ]]; then
        set -- --keychain "$MACOS_KEYCHAIN" "$@"
    fi
    codesign --force --timestamp --sign "$identity" "$@"
}
verify_app() {
    local app=$1
    [[ $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") == "com.st.$project" ]]
    codesign --verify --deep --strict --all-architectures -R="certificate leaf = H\"$identity\"" "$app"
}
notarize() {
    local file=$1 receipt="$1.json" id status
    if [[ ! -s "$receipt" ]]; then
        xcrun notarytool submit "$file" "${auth[@]}" --output-format json > "$receipt.tmp"
        mv "$receipt.tmp" "$receipt"
    fi
    id=$(plutil -extract id raw "$receipt")
    echo "Apple submission $id for ${file##*/}"
    xcrun notarytool wait "$id" "${auth[@]}" --timeout 45m --output-format json > "$receipt.status" ||
        { echo "Check the Apple submission and retry with --resume" >&2; return 1; }
    status=$(plutil -extract status raw "$receipt.status")
    [[ $status == Accepted ]] || { echo "Notarization $status for $id" >&2; return 1; }
}
staple() {
    xcrun stapler staple "$1"
    xcrun stapler validate "$1"
}

case ${1:-} in
    '') mkdir -p "$out"
        mkdir "$stage" || { echo "Pending release in $stage. Use --resume or move it aside." >&2; exit 1; }
        mkdir "$stage/apps"
        version=$(tr -d '[:space:]' < version.txt)
        for arch in arm64 x86_64 universal; do
            zip="mdvu-$version-macos-$arch.zip"
            (cd dist && shasum -a 256 -c "$zip.sha256")
            ditto -x -k "dist/$zip" "$stage/apps"
        done
        for arch in arm64 x86_64 universal; do
            app="$stage/apps/mdvu-$arch.app"
            if [[ $arch == universal ]]; then app="$stage/apps/mdvu.app"; fi
            test -f "$app/Contents/MacOS/mdvu"
            # Each package needs distinct signed slices, even when the universal
            # executable contains the exact same machine code as a thin build.
            plutil -replace MDVuBuildArchitecture -string "$arch" "$app/Contents/Info.plist"
            chmod -R a+rX "$app"
            sign --options runtime --identifier "com.st.mdvu.core.$arch" "$app/Contents/Frameworks/libmdvu_core.dylib"
            sign --options runtime "$app"
            verify_app "$app"
        done
        ditto -c -k --sequesterRsrc "$stage/apps" "$stage/$project-apps.zip"
        ;;
    --resume) test -f "$stage/$project-apps.zip" ;;
    *) echo "Usage: $0 [--resume]" >&2; exit 2 ;;
esac
primary="$stage/apps/$name.app"
version=$(plutil -extract CFBundleShortVersionString raw "$primary/Contents/Info.plist")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    [[ "$GITHUB_REF_NAME" == "v$version" ]] || { echo "Version mismatch" >&2; exit 1; }
fi
notarize "$stage/$project-apps.zip"
for app in "$stage"/apps/*.app; do
    verify_app "$app"
    staple "$app"
    spctl --assess --type execute --verbose=2 "$app"
    syspolicy_check distribution "$app"
done

packages="$stage/packages"
mkdir -p "$packages"
base="$name-$version-macos"
dmg="$packages/$base.dmg"
if [[ ! -s "$dmg.json" ]]; then
    mkdir -p "$stage/volume"
    ditto "$primary" "$stage/volume/$name.app"
    ln -sfn /Applications "$stage/volume/Applications"
    hdiutil create -volname "$name" -srcfolder "$stage/volume" -ov -format UDZO "$dmg"
    sign "$dmg"
fi
notarize "$dmg"
staple "$dmg"
codesign --verify --strict -R="certificate leaf = H\"$identity\"" "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
for arch in arm64 x86_64 universal; do
    app="$stage/apps/mdvu-$arch.app"
    if [[ $arch == universal ]]; then app="$primary"; fi
    ditto -c -k --sequesterRsrc --keepParent "$app" "$packages/$base-$arch.zip"
done
(cd "$packages" && for f in *.dmg *.zip; do shasum -a 256 "$f" > "$f.sha256"; done)
digest=$(awk '{print $1}' "$packages/$base-universal.zip.sha256")
sed -e "s/VERSION_PLACEHOLDER/$version/" -e "s/SHA256_PLACEHOLDER/$digest/" \
    packaging/homebrew/mdvu.rb.template > "$packages/mdvu.rb"
grep -Fxq "  sha256 \"$digest\"" "$packages/mdvu.rb"
grep -Fq 'v#{version}/mdvu-#{version}-macos-universal.zip' "$packages/mdvu.rb"
mv "$packages"/*.zip "$packages"/*.dmg "$packages"/*.sha256 "$out/"
mv "$packages/mdvu.rb" "$out/"
echo "Verified packages saved in $out"
rm -rf "$stage"
