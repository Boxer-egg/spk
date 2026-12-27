#!/bin/bash
# Local signed release builder & optional GitHub uploader.
#
# Why: GitHub hosted macOS runners (macos-latest) can sit in queue for 15+ minutes
# and get cancelled without ever running a step. Building with the exact same
# `make` pipeline and stable `Spk Local Code Signing` certificate on the local
# Mac produces the same signed app without depending on GitHub runner capacity.
#
# Usage:
#   ./Scripts/release.sh                          # local build + verify Spk.zip only
#   ./Scripts/release.sh --clean                  # clean rebuild locally
#   ./Scripts/release.sh --upload v1.7.1          # build and publish GitHub Release
#   ./Scripts/release.sh --upload v1.7.1 --notes-file notes.md --latest
#
# Optional environment:
#   GH_BIN=/path/to/gh        GitHub CLI binary (defaults to /opt/homebrew/bin/gh or PATH)
#   https_proxy / HTTPS_PROXY Honored automatically by curl/git/gh if set.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Spk"
APP_BUNDLE="${APP_NAME}.app"
ZIP_PATH=".build/${APP_NAME}.zip"

UPLOAD=false
TAG=""
CLEAN=false
LATEST=false
NOTES_FILE=""

usage() {
    sed -n '10,22p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --upload)
            UPLOAD=true
            [[ $# -ge 2 ]] || usage
            TAG="$2"
            shift 2
            ;;
        --clean)
            CLEAN=true
            shift
            ;;
        --latest)
            LATEST=true
            shift
            ;;
        --notes-file)
            [[ $# -ge 2 ]] || usage
            NOTES_FILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage
            ;;
    esac
done

if [[ -n "$NOTES_FILE" && ! -f "$NOTES_FILE" ]]; then
    echo "Notes file not found: $NOTES_FILE" >&2
    exit 1
fi

if [[ "$CLEAN" == true ]]; then
    echo "==> make clean"
    make clean
fi

echo "==> Building and signing locally (make all)"
make all

echo "==> Verifying signature and bundle structure"
codesign --verify --deep --strict "$APP_BUNDLE"
[[ -f "${APP_BUNDLE}/Contents/Resources/Assets.car" ]] || { echo "Missing Assets.car" >&2; exit 1; }
[[ -d "${APP_BUNDLE}/Contents/Resources/Spk_Spk.bundle" ]] || { echo "Missing Spk_Spk.bundle" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP_BUNDLE}/Contents/Info.plist")
if [[ -z "$TAG" ]]; then
    TAG="v${VERSION}"
fi

echo "==> Creating fresh zip archive (single ${APP_NAME}.app)"
mkdir -p .build
rm -f "$ZIP_PATH"
zip -qr "$ZIP_PATH" "$APP_BUNDLE"

APP_COUNT=$(unzip -l "$ZIP_PATH" | grep -c "Contents/MacOS/${APP_NAME}$" || true)
if [[ "$APP_COUNT" -ne 1 ]]; then
    echo "Expected exactly 1 app binary in zip, found ${APP_COUNT}" >&2
    exit 1
fi

SHASUM=$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')
SIZE=$(du -h "$ZIP_PATH" | awk '{print $1}')
echo "==> Local package ready: ${ZIP_PATH} (${SIZE}, version ${VERSION})"
echo "    SHA-256: ${SHASUM}"
codesign -dvvv "$APP_BUNDLE" 2>&1 | grep -E "Authority=" || true

if [[ "$UPLOAD" != true ]]; then
    echo "Local build only. To upload: $0 --upload ${TAG}"
    exit 0
fi

GH_BIN="${GH_BIN:-/opt/homebrew/bin/gh}"
if [[ ! -x "$GH_BIN" ]]; then
    GH_BIN="$(command -v gh || true)"
fi
if [[ -z "$GH_BIN" || ! -x "$GH_BIN" ]]; then
    echo "GitHub CLI (gh) not found. Set GH_BIN=/path/to/gh" >&2
    exit 1
fi

ARGS=(release create "$TAG" "$ZIP_PATH" --title "$TAG")
# Do NOT `git push` a v* tag here: pushing tags triggers release.yml on GitHub
# Actions, which would race this local upload. When the remote tag doesn't exist
# yet, gh creates it via the Releases API at --target without firing tag-push CI.
if ! git ls-remote --exit-code --tags origin "refs/tags/${TAG}" >/dev/null 2>&1; then
    ARGS+=(--target "$(git rev-parse HEAD)")
fi
if [[ "$LATEST" == true ]]; then
    ARGS+=(--latest)
fi
if [[ -n "$NOTES_FILE" ]]; then
    ARGS+=(--notes-file "$NOTES_FILE")
else
    ARGS+=(--generate-notes)
fi

echo "==> Publishing GitHub Release ${TAG}"
"$GH_BIN" "${ARGS[@]}"
echo "==> Done. Release URL:"
"$GH_BIN" release view "$TAG" --json url --jq .url
