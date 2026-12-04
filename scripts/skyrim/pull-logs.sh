#!/usr/bin/env bash
# Copy Madeira's logs, config and Skyrim INIs from the phone to the Mac.
#
#   scripts/skyrim/pull-logs.sh [label]
#
# Output: logs/skyrim/<timestamp>[-label]/ (git-ignored). Wine, FEX ([FEX-iOS])
# and DXMT all write into Documents/madeira-log.txt; the previous session is
# madeira-log.prev.txt and the last game's log madeira-last-game-log.txt.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/scripts/skyrim/local.env"
: "${BUNDLE_ID:?}" "${DEVICE:?}"

STAMP="$(date +%Y%m%d-%H%M%S)${1:+-$1}"
OUT="$ROOT/logs/skyrim/$STAMP"
mkdir -p "$OUT"

pull() { # <path in container> [dest name]
  local src="$1" dst="$OUT/${2:-$(basename "$1")}"
  if xcrun devicectl device copy from --device "$DEVICE" \
       --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
       --source "$src" --destination "$dst" >/dev/null 2>&1; then
    echo "  ok   $src"
  else
    echo "  --   $src (absent)"
  fi
}

echo "Pulling from $DEVICE ($BUNDLE_ID) into $OUT"
pull Documents/madeira-log.txt
pull Documents/madeira-log.prev.txt
pull Documents/madeira-last-game-log.txt
pull Documents/madeira-summary.txt
pull Documents/Give-to-Claude-with-log-and-cfg.txt
pull Documents/madeira.cfg
pull Documents/madeira-dock-installs.json

MYGAMES="Documents/wine/drive_c/users/mythic/Documents/My Games/Skyrim Special Edition"
pull "$MYGAMES/Skyrim.ini"
pull "$MYGAMES/SkyrimPrefs.ini"
pull "$MYGAMES/SkyrimCustom.ini"

# iOS crash and jetsam (memory kill) reports for this app, if any.
mkdir -p "$OUT/crash"
xcrun devicectl device info files --device "$DEVICE" --domain-type systemCrashLogs 2>/dev/null \
  | grep -oE '(Madeira|JetsamEvent)[^ ]*\.ips' | sort -u | tail -10 | while read -r f; do
    xcrun devicectl device copy from --device "$DEVICE" --domain-type systemCrashLogs \
      --source "$f" --destination "$OUT/crash/$f" >/dev/null 2>&1 && echo "  ok   crash/$f"
  done

if [[ -f "$OUT/madeira-log.txt" ]]; then
  echo
  echo "Last error-looking lines:"
  grep -nE 'err:|c000001d|EXCEPTION|unimplemented|not found|Unhandled|jetsam|FATAL' \
    "$OUT/madeira-log.txt" | tail -15
fi
echo "$OUT"
