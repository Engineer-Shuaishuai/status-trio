#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <version> [release-notes-file]" >&2
  exit 1
fi

VERSION="$1"
NOTES_FILE="${2:-}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GITHUB_REPO="Engineer-Shuaishuai/status-trio"
GITEE_REPO="Engineer-Shuaishuai/status-trio"
BRANCH="personal/liquid-glass"
ASSET_NAME="StatusTrio-LiquidGlass-app.zip"
CERT_SHA1="BE85685162AAAD317F2A1698D23EF4F1E73F98EA"
GITEE_TOKEN_FILE="${GITEE_TOKEN_FILE:-$HOME/.config/status-trio/gitee_token}"

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
APP_PATH="${APP_OUTPUT_PATH:-${TMP_DIR}/StatusTrio-LiquidGlass.app}"

cd "$REPO_ROOT"

echo "==> Building signed Release bundle (${VERSION})..."
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  BUNDLE_ID=com.lingsmbp.StatusTrio.dev.liquid-glass \
  APP_NAME=StatusTrio \
  DEVELOPMENT_CODENAME=LiquidGlass \
  DISABLE_PRODUCTION_UPDATES=1 \
  APP_OUTPUT_PATH="$APP_PATH" \
  CODE_SIGN_IDENTITY="$CERT_SHA1" \
  bash scripts/build-app.sh release no-open

ZIP_PATH="${TMP_DIR}/${ASSET_NAME}"
echo "==> Creating temporary archive ${ZIP_PATH}..."
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"

echo "==> Pushing branch and tag ${VERSION} to GitHub..."
git tag -f "$VERSION"
git push origin "$BRANCH"
git push origin "refs/tags/${VERSION}"

NOTES_BODY="Release ${VERSION}"
if [[ -n "$NOTES_FILE" && -f "$NOTES_FILE" ]]; then
  NOTES_BODY="$(cat "$NOTES_FILE")"
fi

echo "==> Publishing GitHub Release ${VERSION}..."
if gh release view "$VERSION" -R "$GITHUB_REPO" >/dev/null 2>&1; then
  gh release upload "$VERSION" "$ZIP_PATH" --clobber -R "$GITHUB_REPO"
else
  gh release create "$VERSION" "$ZIP_PATH" \
    -R "$GITHUB_REPO" \
    --target "$BRANCH" \
    --title "$VERSION" \
    --notes "$NOTES_BODY"
fi

if [[ -f "$GITEE_TOKEN_FILE" ]]; then
  ASKPASS="${TMP_DIR}/gitee-askpass.sh"
  cat > "$ASKPASS" <<EOF
#!/bin/sh
case "\$1" in
  *Username*) printf '%s\n' 'Engineer-Shuaishuai' ;;
  *Password*) cat "${GITEE_TOKEN_FILE}" ;;
esac
EOF
  chmod 700 "$ASKPASS"

  echo "==> Pushing branch and tag ${VERSION} to Gitee..."
  GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="$ASKPASS" git push gitee "$BRANCH"
  GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="$ASKPASS" git push gitee "refs/tags/${VERSION}"

  echo "==> Publishing Gitee Release ${VERSION}..."
  GITEE_TOKEN="$(cat "$GITEE_TOKEN_FILE")"
  RELEASE_ID="$(python3 - "$GITEE_REPO" "$VERSION" "$BRANCH" "$NOTES_BODY" "$GITEE_TOKEN" <<'PY'
import json, sys, urllib.request, urllib.error

repo, tag, branch, body, token = sys.argv[1:6]
base = f"https://gitee.com/api/v5/repos/{repo}/releases"

def request_json(url, method="GET", payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req) as resp:
        return json.load(resp)

existing_id = None
try:
    rel = request_json(f"{base}/tags/{tag}?access_token={token}")
    if isinstance(rel, dict):
        existing_id = rel.get("id")
except urllib.error.HTTPError:
    existing_id = None

if existing_id:
    print(existing_id)
else:
    created = request_json(base, method="POST", payload={
        "access_token": token,
        "tag_name": tag,
        "name": tag,
        "body": body,
        "prerelease": False,
        "target_commitish": branch,
    })
    print(created["id"])
PY
)"
  curl -fsS -X POST "https://gitee.com/api/v5/repos/${GITEE_REPO}/releases/${RELEASE_ID}/attach_files" \
    -F "access_token=${GITEE_TOKEN}" \
    -F "file=@${ZIP_PATH}" >/dev/null
  echo "==> Gitee Release ${VERSION} published (id=${RELEASE_ID})."
else
  echo "==> Skipping Gitee sync (no token file at ${GITEE_TOKEN_FILE})."
fi

echo "==> Done! dist/ remains clean of zip files."
