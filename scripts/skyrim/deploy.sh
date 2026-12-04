#!/usr/bin/env bash
# Build, sign and install Madeira on the phone in one step.
#
# Needs the native libraries from tools/build-ipa.sh (run it once first) and
# scripts/skyrim/local.env (see local.env.example).
#
#   scripts/skyrim/deploy.sh            build + sign + install
#   scripts/skyrim/deploy.sh --no-install
#
# Mirrors tools/build/package-ipa.sh (Debug configuration, runtime components
# bundled after xcodebuild), but signs with your own team so the
# increased-memory-limit entitlement comes from a real provisioning profile.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export PATH="$(brew --prefix rustup 2>/dev/null)/bin:$HOME/.cargo/bin:$(brew --prefix bison)/bin:$(brew --prefix llvm)/bin:$PATH"
# shellcheck disable=SC1091
source "$ROOT/scripts/skyrim/local.env"
: "${TEAM_ID:?set TEAM_ID in local.env}" "${BUNDLE_ID:?set BUNDLE_ID in local.env}" "${DEVICE:?set DEVICE in local.env}"

INSTALL=1
[[ "${1:-}" == "--no-install" ]] && INSTALL=0

CONFIGURATION="${CONFIGURATION:-Debug}"
DERIVED="$ROOT/app/DerivedData-signed"
APP="$DERIVED/Build/Products/$CONFIGURATION-iphoneos/Madeira.app"
WORK="$ROOT/app/DerivedData-signed/skyrim-sign"
mkdir -p "$WORK"

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

# Free Personal Teams cannot sign every capability. ENTITLEMENTS=minimal drops
# extended-virtual-addressing (needed only for the WoW64 32-bit guest window;
# Skyrim SE is 64-bit) and keeps increased-memory-limit.
# A command-line CODE_SIGN_ENTITLEMENTS would apply to every target (the JIT
# helper and memory-host extensions too), so the app's own file is edited for
# the build and restored afterwards.
ENT_SRC="$ROOT/app/Madeira/Madeira.entitlements"
ENT_ARGS=()
if [[ "${ENTITLEMENTS:-full}" == "minimal" ]]; then
  cp "$ENT_SRC" "$WORK/Madeira.entitlements.orig"
  trap 'cp "$WORK/Madeira.entitlements.orig" "$ENT_SRC"' EXIT
  /usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.kernel.extended-virtual-addressing' \
    "$ENT_SRC" 2>/dev/null || true
fi

log "xcodebuild ($CONFIGURATION, team $TEAM_ID, $BUNDLE_ID)"
xcodebuild \
  -project "$ROOT/app/Madeira.xcodeproj" \
  -scheme Madeira \
  -configuration "$CONFIGURATION" \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  IPHONEOS_DEPLOYMENT_TARGET=18.0 \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  MADEIRA_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  CODE_SIGN_STYLE=Automatic \
  ${ENT_ARGS[@]+"${ENT_ARGS[@]}"} \
  build > "$WORK/xcodebuild.log" 2>&1 && XB=0 || XB=$?
grep -E 'error:|\*\* BUILD' "$WORK/xcodebuild.log" | tail -20 || true
[[ $XB -eq 0 ]] || die "xcodebuild failed ($XB); see $WORK/xcodebuild.log"
[[ -d "$APP" ]] || die "Madeira.app missing at $APP"

# The identity and entitlements Xcode actually signed with (from the profile).
IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)/\1/p' | head -1)"
[[ -n "$IDENTITY" ]] || die "could not read the signing identity from $APP"
codesign -d --entitlements - --xml "$APP" > "$WORK/signed.entitlements" 2>/dev/null

log "Bundling runtime components"
python3 "$ROOT/tools/build/runtime-components.py" bundle "$APP"

log "Re-signing after bundling ($IDENTITY)"
# Sign loose Mach-O files the bundle step added (dylibs), innermost first.
while IFS= read -r -d '' f; do
  if file -b "$f" | grep -q 'Mach-O'; then
    codesign --force --sign "$IDENTITY" --timestamp=none "$f"
  fi
done < <(find "$APP" -type f \( -name '*.dylib' -o -name '*.so' \) -not -path '*/_CodeSignature/*' -print0)
codesign --force --sign "$IDENTITY" --timestamp=none \
  --entitlements "$WORK/signed.entitlements" "$APP"
codesign --verify --strict "$APP" || die "signature does not verify"

log "Entitlements check"
for key in com.apple.security.cs.allow-jit get-task-allow \
           com.apple.developer.kernel.increased-memory-limit \
           com.apple.developer.kernel.extended-virtual-addressing; do
  if grep -q "$key" "$WORK/signed.entitlements"; then
    echo "  [x] $key"
  else
    echo "  [ ] $key  (missing: Memory+ will be red if this is increased-memory-limit)"
  fi
done

if [[ $INSTALL -eq 1 ]]; then
  log "Installing on $DEVICE"
  xcrun devicectl device install app --device "$DEVICE" "$APP"
  echo "Installed. On the phone: open Madeira, check JIT and Memory+ in Settings."
fi
