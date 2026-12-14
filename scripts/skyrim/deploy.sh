#!/usr/bin/env bash
# Build, sign and install Madeira on the phone.
#
# Needs the native libraries from tools/build-ipa.sh (run it once first) and
# scripts/skyrim/local.env (see local.env.example).
#
#   scripts/skyrim/deploy.sh                 build + sign + install
#   scripts/skyrim/deploy.sh --no-install    build + sign only
#   scripts/skyrim/deploy.sh --renew         re-sign the last build with fresh
#                                            7-day profiles, then install
#   scripts/skyrim/deploy.sh --renew --no-install
#
# Every successful build is copied to app/DerivedData-signed/deployed/Madeira.app
# (the "snapshot"). --renew does not rebuild what gets installed: it asks Xcode
# for new profiles through an ordinary build, then moves those profiles and their
# entitlements onto the snapshot and re-signs it. So a renewal reinstalls exactly
# the app the phone already runs, whatever the working tree holds now. This is
# what Orchestrator's keep-alive runs (its `renew` command).
#
# Mirrors tools/build/package-ipa.sh (Debug configuration, runtime components
# bundled after xcodebuild), but signs with your own team so the
# increased-memory-limit entitlement comes from a real provisioning profile.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export PATH="$(brew --prefix rustup 2>/dev/null)/bin:$HOME/.cargo/bin:$(brew --prefix bison)/bin:$(brew --prefix llvm)/bin:$PATH"
# shellcheck disable=SC1091
source "$ROOT/scripts/skyrim/local.env"
: "${TEAM_ID:?set TEAM_ID in local.env}" "${BUNDLE_ID:?set BUNDLE_ID in local.env}"

INSTALL=1
RENEW=0
for arg in "$@"; do
  case "$arg" in
    --no-install) INSTALL=0 ;;
    --renew) RENEW=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done
[[ $INSTALL -eq 0 ]] || : "${DEVICE:?set DEVICE in local.env}"

CONFIGURATION="${CONFIGURATION:-Debug}"
DERIVED="$ROOT/app/DerivedData-signed"
APP="$DERIVED/Build/Products/$CONFIGURATION-iphoneos/Madeira.app"
SNAPSHOT="$DERIVED/deployed/Madeira.app"
WORK="$DERIVED/skyrim-sign"
mkdir -p "$WORK"

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

[[ $RENEW -eq 0 || -d "$SNAPSHOT" ]] || die "--renew needs an earlier build at $SNAPSHOT; run without --renew first"

# Free Personal Teams cannot sign every capability. ENTITLEMENTS=minimal drops
# extended-virtual-addressing (needed only for the WoW64 32-bit guest window;
# Skyrim SE is 64-bit) and keeps increased-memory-limit.
# A command-line CODE_SIGN_ENTITLEMENTS would apply to every target (the JIT
# helper and memory-host extensions too), so the app's own file is edited for
# the build and restored afterwards.
ENT_SRC="$ROOT/app/Madeira/Madeira.entitlements"
if [[ "${ENTITLEMENTS:-full}" == "minimal" ]]; then
  cp "$ENT_SRC" "$WORK/Madeira.entitlements.orig"
  trap 'cp "$WORK/Madeira.entitlements.orig" "$ENT_SRC"' EXIT
  /usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.kernel.extended-virtual-addressing' \
    "$ENT_SRC" 2>/dev/null || true
fi

if [[ $RENEW -eq 1 ]]; then
  # A cached profile keeps its first expiry date, so move this app's cached
  # profiles aside (app and extensions) and let Xcode make new ones.
  PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  # One folder per run, so a failed signing puts back exactly what it moved.
  ASIDE="$WORK/old-profiles/$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$ASIDE"
  for f in "$PROFILES"/*.mobileprovision; do
    [[ -e "$f" ]] || continue
    if security cms -D -i "$f" 2>/dev/null | grep -qF "<string>iOS Team Provisioning Profile: $BUNDLE_ID"; then
      mv -f "$f" "$ASIDE/" && echo "Moved aside cached profile $(basename "$f")"
    fi
  done
fi

# Puts back the profiles moved aside above (never over a newer one of the same name).
restore_profiles() {
  [[ -n "${ASIDE:-}" ]] || return 0
  for f in "$ASIDE"/*.mobileprovision; do
    [[ -e "$f" && ! -e "$PROFILES/$(basename "$f")" ]] || continue
    mv "$f" "$PROFILES/" && echo "Put back cached profile $(basename "$f")"
  done
}

BUILD_NUMBER="${CURRENT_PROJECT_VERSION:-$(git -C "$ROOT" rev-list --count HEAD)}"
log "xcodebuild ($CONFIGURATION, team $TEAM_ID, $BUNDLE_ID, build $BUILD_NUMBER)"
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
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  build > "$WORK/xcodebuild.log" 2>&1 && XB=0 || XB=$?
grep -E 'error:|\*\* BUILD' "$WORK/xcodebuild.log" | tail -20 || true
if [[ $XB -ne 0 ]]; then
  restore_profiles
  if grep -q "maximum App ID limit has been reached" "$WORK/xcodebuild.log"; then
    die "Apple refused new App IDs: a free account may create 10 per 7 days, and free App IDs expire 7 days after they are made. Nothing was changed; the installed app runs until its profile expires. Try again later."
  fi
  die "xcodebuild failed ($XB); see $WORK/xcodebuild.log"
fi
[[ -d "$APP" ]] || die "Madeira.app missing at $APP"

# The identity and entitlements Xcode actually signed with (from the profile).
IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)/\1/p' | head -1)"
[[ -n "$IDENTITY" ]] || die "could not read the signing identity from $APP"
codesign -d --entitlements - --xml "$APP" > "$WORK/signed.entitlements" 2>/dev/null

if [[ $RENEW -eq 1 ]]; then
  log "Re-signing the snapshot with the new profiles ($IDENTITY)"
  # Nested code keeps its signatures (same certificate); only each bundle's
  # profile and its own signature change, extensions before the app.
  resign_bundle() { # <bundle in snapshot> <same bundle in the fresh build>
    local snap="$1" fresh="$2" ent
    [[ -f "$fresh/embedded.mobileprovision" ]] || die "no new profile in $fresh"
    cp -f "$fresh/embedded.mobileprovision" "$snap/embedded.mobileprovision"
    ent="$WORK/$(basename "$snap").entitlements"
    codesign -d --entitlements - --xml "$fresh" > "$ent" 2>/dev/null
    if [[ -s "$ent" ]]; then
      codesign --force --sign "$IDENTITY" --timestamp=none --entitlements "$ent" "$snap"
    else
      codesign --force --sign "$IDENTITY" --timestamp=none "$snap"
    fi
  }
  for appex in "$SNAPSHOT"/PlugIns/*.appex; do
    [[ -d "$appex" ]] || continue
    resign_bundle "$appex" "$APP/PlugIns/$(basename "$appex")"
  done
  resign_bundle "$SNAPSHOT" "$APP"
else
  log "Bundling runtime components"
  python3 "$ROOT/tools/build/runtime-components.py" bundle "$APP"

  log "Re-signing after bundling ($IDENTITY)"
  # Sign the loose Mach-O files the bundle step added (gl/, d3d12/ …). Xcode's
  # own products (extensions, frameworks, debug dylibs) are already signed.
  while IFS= read -r -d '' f; do
    if file -b "$f" | grep -q 'Mach-O'; then
      codesign --force --sign "$IDENTITY" --timestamp=none "$f"
    fi
  done < <(find "$APP" -type f \( -name '*.dylib' -o -name '*.so' \) \
             -not -path '*/_CodeSignature/*' -not -path "$APP/PlugIns/*" -not -path "$APP/Frameworks/*" \
             -not -name '*.debug.dylib' -not -name '__preview.dylib' -print0)
  codesign --force --sign "$IDENTITY" --timestamp=none \
    --entitlements "$WORK/signed.entitlements" "$APP"
  codesign --verify --strict "$APP" || die "signature does not verify"

  log "Saving the snapshot"
  rm -rf "$SNAPSHOT.tmp" && mkdir -p "$(dirname "$SNAPSHOT")"
  ditto "$APP" "$SNAPSHOT.tmp" && rm -rf "$SNAPSHOT" && mv "$SNAPSHOT.tmp" "$SNAPSHOT"
fi

codesign --verify --strict "$SNAPSHOT" || die "snapshot signature does not verify"

log "Entitlements check"
codesign -d --entitlements - --xml "$SNAPSHOT" > "$WORK/snapshot.entitlements" 2>/dev/null
for key in get-task-allow com.apple.developer.kernel.increased-memory-limit \
           com.apple.developer.kernel.extended-virtual-addressing; do
  if grep -q "$key" "$WORK/snapshot.entitlements"; then
    echo "  [x] $key"
  else
    echo "  [ ] $key"
  fi
done
grep -q increased-memory-limit "$WORK/snapshot.entitlements" \
  || echo "  WARNING: no increased-memory-limit: Memory+ will be red and games will be killed early."
EXPIRY="$(security cms -D -i "$SNAPSHOT/embedded.mobileprovision" | plutil -extract ExpirationDate raw -o - - 2>/dev/null || true)"
echo "  Profile expires: ${EXPIRY:-unknown}"

if [[ $INSTALL -eq 1 ]]; then
  log "Installing on $DEVICE"
  xcrun devicectl device install app --device "$DEVICE" "$SNAPSHOT"
  echo "Installed. On the phone: open Madeira, check JIT and Memory+ in Settings."
fi
echo "App: $SNAPSHOT"
