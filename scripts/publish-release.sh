#!/bin/bash
set -euo pipefail
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"
LIVE=0
for arg in "$@"; do
    case "$arg" in
        -y|--yes) LIVE=1 ;;
        -h|--help)
            cat <<'USAGE'
Usage: ./build.sh publish [-y|--yes]

Without --yes: validate all six packages from successful CI for the current
clean develop commit and preview publication. No tag or release is created.
With --yes: sign and notarize the tested macOS packages on this Mac, advance
main to the tested commit, tag it, publish all six packages, update Homebrew
and the website, then bump develop's minor version. Existing tags are never replaced.
USAGE
            exit 0 ;;
        *) echo "Unknown argument: $arg" >&2; exit 2 ;;
    esac
done
[ "$(git branch --show-current)" = develop ] || { echo "Release from develop." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes before releasing." >&2; exit 1; }
gh auth status >/dev/null
VERSION=$(tr -d '[:space:]' < version.txt)
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid version: $VERSION" >&2; exit 1; }
TAG="v$VERSION"
SOURCE_COMMIT=$(git rev-parse HEAD)
TEMP=$(mktemp -d /tmp/mdvu-release.XXXXXX)
trap 'rm -rf "$TEMP"' EXIT
awk -v ver="$VERSION" '$0 ~ "^## \\[" ver "\\]" {found=1;next} found && /^## \[/ {exit} found {print}' CHANGELOG.md > "$TEMP/notes.md"
[ -s "$TEMP/notes.md" ] || { echo "Missing CHANGELOG notes for $VERSION" >&2; exit 1; }
RUN=$(gh run list --repo stpork/mdvu --workflow ci.yml --branch develop --commit "$SOURCE_COMMIT" --event push --status success --limit 1 --json databaseId --jq '.[0].databaseId // empty')
[ -n "$RUN" ] || { echo "Push develop and wait for successful CI on $SOURCE_COMMIT first." >&2; exit 1; }
gh run download "$RUN" --repo stpork/mdvu --name mdvu-macos-release --name mdvu-windows-x86_64 --dir "$TEMP/artifacts"
mkdir "$TEMP/packages"
cp "$TEMP/artifacts/mdvu-macos-release/"* "$TEMP/packages/"
cp "$TEMP/artifacts/mdvu-windows-x86_64/"*.zip* "$TEMP/artifacts/mdvu-windows-x86_64/"*.msi* "$TEMP/packages/"
python3 scripts/release-assets.py "$TEMP/packages" "$VERSION"
cat "$TEMP/notes.md"
echo "Validated all six packages from CI run $RUN for $SOURCE_COMMIT."
if [ "$LIVE" -eq 0 ]; then
    echo "Preview complete. Run ./build.sh publish --yes on the local release Mac to publish $TAG."
    exit 0
fi

git fetch origin main develop --tags
[ "$(git rev-parse main)" = "$(git rev-parse origin/main)" ] || { echo "Local main must match origin/main." >&2; exit 1; }
git merge-base --is-ancestor main develop || { echo "Merge main into develop and rerun CI first." >&2; exit 1; }
if git show-ref --verify --quiet "refs/tags/$TAG"; then
    [[ "$(git rev-parse "$TAG^{commit}")" == "$SOURCE_COMMIT" ]] || {
        echo "$TAG belongs to another commit." >&2; exit 1;
    }
    if [[ $(gh release view "$TAG" --repo stpork/mdvu --json isDraft --jq .isDraft 2>/dev/null || true) == false ]]; then
        echo "$TAG is already public." >&2; exit 1
    fi
fi
[ "$(git rev-parse origin/develop)" = "$SOURCE_COMMIT" ] || { echo "Push this develop commit first." >&2; exit 1; }

# Keep Apple receipts and signed packages across timeouts and draft upload
# failures. Never reuse them for another source commit.
SIGNED="$ROOT/dist/publish/$SOURCE_COMMIT"
if [[ -f "$SIGNED/verified.sha256" ]]; then
    (cd "$SIGNED" && shasum -a 256 -c verified.sha256)
else
    export MDVU_DIST_DIR="$TEMP/packages" MDVU_SIGNED_DIR="$SIGNED"
    if [[ -s "$SIGNED/.notary/mdvu-apps.zip" ]]; then
        scripts/sign-macos.sh --resume
    else
        scripts/sign-macos.sh
    fi
    (cd "$SIGNED" && shasum -a 256 mdvu.rb *.zip *.dmg > verified.tmp && mv verified.tmp verified.sha256)
fi

# Assemble a fresh draft from signed Mac outputs and the tested Windows files.
RELEASE="$TEMP/release"
mkdir "$RELEASE"
WIN="$TEMP/artifacts/mdvu-windows-x86_64"
cp "$SIGNED/"*.zip* "$SIGNED/"*.dmg* "$SIGNED/mdvu.rb" "$RELEASE/"
cp "$WIN/"*.zip* "$WIN/"*.msi* "$WIN/mdvu.json" "$WIN/com.st.mdvu.yaml" "$RELEASE/"
test -s "$RELEASE/mdvu.rb"
python3 scripts/release-assets.py "$RELEASE" "$VERSION"

# Signing may have taken a while. Tag the exact tested commit or stop.
[ "$(git rev-parse HEAD)" = "$SOURCE_COMMIT" ] && [ -z "$(git status --porcelain)" ] || {
    echo "Checkout changed during signing." >&2; exit 1;
}
git switch main
git merge --ff-only "$SOURCE_COMMIT"
git switch develop
if ! git show-ref --verify --quiet "refs/tags/$TAG"; then
    git tag -a "$TAG" "$SOURCE_COMMIT" -m "mdvu release $TAG"
fi
[[ "$(git rev-parse "$TAG^{commit}")" == "$SOURCE_COMMIT" && "$(git rev-parse main)" == "$SOURCE_COMMIT" ]]
git push --atomic origin main "$TAG"
python3 scripts/release-assets.py "$RELEASE" "$VERSION" --publish --commit "$SOURCE_COMMIT"
[ "$(gh release view "$TAG" --repo stpork/mdvu --json isDraft --jq .isDraft)" = false ]

# Use the cask from the published build; its checksum must match that archive.
gh release download "$TAG" --repo stpork/mdvu --pattern mdvu.rb --dir "$TEMP/published"
gh repo clone stpork/homebrew-tap "$TEMP/tap"
mkdir -p "$TEMP/tap/Casks"
cp "$TEMP/published/mdvu.rb" "$TEMP/tap/Casks/mdvu.rb"
git -C "$TEMP/tap" add Casks/mdvu.rb
if ! git -C "$TEMP/tap" diff --cached --quiet; then
    git -C "$TEMP/tap" commit -m "Update mdvu to $TAG"
    git -C "$TEMP/tap" push
fi
gh workflow run 'Deploy MDVu website' --repo stpork/stpork.github.io --ref main

NEXT_VERSION=$(python3 -c 'import sys; a,b,_=map(int,sys.argv[1].split(".")); print(f"{a}.{b+1}.0")' "$VERSION")
python3 scripts/set-version.py "$NEXT_VERSION"
git add version.txt packaging/macos/Info.plist src/core/Cargo.toml src/windows/Cargo.toml Cargo.lock
git commit -m "chore: bump version to $NEXT_VERSION"
git push origin develop
echo "Published $TAG with all six packages. Website refresh requested; develop is $NEXT_VERSION."
