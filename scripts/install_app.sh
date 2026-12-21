#!/usr/bin/env bash
# Build Freefall.app with its brain inside and put it in /Applications.
# Refuses to install an app that has no brain: that app opens to
# "Not reachable: Freefall could not find its brain" (2026-12-21).
#
#   scripts/install_app.sh            build, add the brain, sign, install, check
#   scripts/install_app.sh --check    only check the installed app has a brain
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${FREEFALL_INSTALL_DEST:-/Applications/Freefall.app}"
fail() { echo "error: $*" >&2; exit 1; }

# The app finds its brain inside itself, or through brain.json (make app).
has_brain() {
  local app="$1" py="$1/Contents/Resources/brain/python/bin/python3"
  if [ -x "$py" ]; then "$py" -I -c "import freefall" 2>/dev/null && return 0; fi
  local rec="$HOME/Library/Application Support/Freefall/brain.json"
  [ -f "$rec" ] && python3 -c "import json,os,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if os.path.exists(d.get('python','')) else 1)" "$rec"
}

if [ "${1:-}" = "--check" ]; then
  has_brain "$DEST" || fail "$DEST has no brain inside and no brain.json; run scripts/install_app.sh"
  echo "ok: $DEST has its brain"; exit 0
fi

WORK="$(mktemp -d /tmp/freefall-install.XXXXXX)"
"$ROOT/app/scripts/bundle.sh"
ditto "$ROOT/app/build/Freefall.app" "$WORK/Freefall.app"
APP="$WORK/Freefall.app"
if [ -x "$DEST/Contents/Resources/brain/python/bin/python3" ]; then
  echo "==> reusing the brain from $DEST"
  ditto "$DEST/Contents/Resources/brain" "$APP/Contents/Resources/brain"
else
  echo "==> building the brain (first install on this Mac)"
  python3 "$ROOT/scripts/dmg_brain.py" stage --app "$APP" --cache "$HOME/Library/Caches/Freefall/brain-stage"
fi
# macOS ties Screen Recording and Accessibility to the signing certificate, so
# the app keeps the same one as `make app`: "Freefall Local Signing" when
# scripts/setup-signing.sh made it on this Mac, else Apple Development.
LOCAL_KC="$HOME/Library/Keychains/freefall-signing.keychain-db"
if [ -z "${FREEFALL_IDENTITY:-}" ] && [ -f "$LOCAL_KC" ]; then
  python3 "$ROOT/scripts/dmg_brain.py" sign --app "$APP" --identity "" --work "$WORK/sign"
  OLD_KCS="$(security list-keychains -d user | tr -d '"' | sed 's/^ *//')"
  trap 'security list-keychains -d user -s $OLD_KCS' EXIT
  SIGN_ID="$(cd "$ROOT/app" && scripts/local-identity.sh)"
  security list-keychains -d user -s $OLD_KCS "$LOCAL_KC"
  codesign --keychain "$LOCAL_KC" --force --options runtime \
    --entitlements "$ROOT/app/Resources/Freefall.entitlements" --sign "$SIGN_ID" "$APP"
  echo "    signed with Freefall Local Signing"
else
  IDENTITY="${FREEFALL_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')}"
  python3 "$ROOT/scripts/dmg_brain.py" sign --app "$APP" --identity "$IDENTITY" --work "$WORK/sign"
fi
codesign --verify --strict "$APP" || fail "the new build's signature does not verify; not installing"
has_brain "$APP" || fail "the new build has no working brain; not installing"

osascript -e 'quit app "Freefall"' >/dev/null 2>&1 || true
sleep 2
pkill -x Freefall >/dev/null 2>&1 || true
[ -d "$DEST" ] && mv "$DEST" "$WORK/Freefall-previous.app"
ditto "$APP" "$DEST"
open -g -a "$DEST"
# Done only when the app's brain answers on its port, not when it merely started.
for _ in $(seq 1 60); do
  nc -z 127.0.0.1 "${FREEFALL_PORT:-8765}" 2>/dev/null && { echo "ok: installed, brain answering (previous copy in $WORK)"; exit 0; }
  sleep 0.5
done
fail "installed, but the brain did not answer within 30 s; previous copy in $WORK"
