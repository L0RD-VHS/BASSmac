#!/bin/bash
# Prepare locally by default. Remote changes require explicit --publish.
set -euo pipefail
cd "$(dirname "$0")"
MODE=prepare
BINARY=0
for arg in "$@"; do
    case "$arg" in
        --prepare) MODE=prepare ;;
        --publish) MODE=publish ;;
        --binary) BINARY=1 ;;
        *) echo "Usage: ./release.sh [--prepare | --publish] [--binary]" >&2; exit 2 ;;
    esac
done
command -v python3 >/dev/null || { echo 'Python 3 is required.' >&2; exit 1; }
VERSION="$(python3 tools/release.py version)"
TAG="v$VERSION"
SOURCE="dist/BASSmac-$VERSION-source.zip"
if [[ "$MODE" == publish ]]; then
    command -v gh >/dev/null || { echo 'Install GitHub CLI: brew install gh; then gh auth login.' >&2; exit 1; }
    [[ "$(git rev-parse --show-toplevel)" == "$PWD" ]] || { echo 'Run from the root of your BASSmac repository clone.' >&2; exit 1; }
    [[ "$(git branch --show-current)" == main ]] || { echo 'Switch to main first.' >&2; exit 1; }
    git diff --cached --quiet || { echo 'Commit or unstage existing staged changes first.' >&2; exit 1; }
    REPO="$(python3 tools/release.py repo "$(git remote get-url origin)")"
    gh auth status --hostname github.com
    gh repo view "$REPO" --json nameWithOwner >/dev/null
    git fetch origin main
    git merge-base --is-ancestor origin/main HEAD || { echo 'Remote main has changes. Integrate them first; no force push will be made.' >&2; exit 1; }
    # Check before changing GitHub. Refuse to overwrite any existing release.
    if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
        echo "Release $TAG already exists. Increment CFBundleShortVersionString and CFBundleVersion before releasing again." >&2; exit 1
    fi
    REMOTE_TAG="$(git ls-remote --tags origin "refs/tags/$TAG")"
    [[ -z "$REMOTE_TAG" ]] || { echo "Remote tag $TAG already exists. Inspect it before publishing." >&2; exit 1; }
    ./test.sh
    ./build.sh
elif [[ "$BINARY" == 1 ]]; then
    ./test.sh
    ./build.sh
fi
python3 tools/release.py prepare
ASSETS=("$SOURCE")
if [[ "$BINARY" == 1 ]]; then
    # Only use --binary when you have reviewed the redistribution terms of
    # BASS and all bundled add-ons. This is a locally signed, not notarized app.
    APPZIP="dist/BASSmac-$VERSION-arm64.zip"
    rm -f "$APPZIP"
    /usr/bin/ditto -c -k --keepParent "dist/BASSmac.app" "$APPZIP"
    ASSETS+=("$APPZIP")
fi
if [[ "$MODE" == prepare ]]; then
    printf 'Prepared locally: %s\n' "${ASSETS[@]}"
    echo 'Nothing has been pushed. Use --publish to test, build and publish.'
    exit 0
fi
# Stage known source/site paths only. Never stage .build, dist, personal SDKs
# or unrelated work elsewhere in the clone. The tracked docs source asset is
# updated on main, which triggers existing branch-based Pages deployment.
git add -A -- Sources Tests Resources Vendor/Addons/README.txt tools docs Info.plist README.md RELEASE_NOTES.md .gitignore build.sh test.sh release.sh
if ! git diff --cached --quiet; then git commit -m "Release BASSmac $TAG"; fi
git push origin main
SHA="$(git rev-parse HEAD)"
gh release create "$TAG" "${ASSETS[@]}" --repo "$REPO" --target "$SHA" --title "BASSmac $VERSION" --notes-file RELEASE_NOTES.md --prerelease
echo "Published https://github.com/$REPO/releases/tag/$TAG"
echo 'GitHub Pages updates automatically if configured for main /docs.'
