#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Reads a built MONO.app and says whether it is fit for a release.
#
#   scripts/release/verify-app.sh release   path/to/MONO.app   everything
#   scripts/release/verify-app.sh community path/to/MONO.app   the same without Apple's part
#   scripts/release/verify-app.sh rehearsal path/to/MONO.app   all but the Developer ID
#
# It looks at every program in the bundle, found by content and not by a list:
# a helper added later is checked without touching this script.

set -euo pipefail
MODE="${1:?usage: verify-app.sh release|rehearsal path/to/MONO.app}"
APP="${2:?usage: verify-app.sh release|rehearsal path/to/MONO.app}"
APP="${APP%/}"
[[ "$MODE" == "release" || "$MODE" == "community" || "$MODE" == "rehearsal" ]] || { echo "unknown mode '$MODE'" >&2; exit 2; }
[[ -f "$APP/Contents/Info.plist" ]] || { echo "no application at $APP" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENTITLEMENTS="$ROOT/packaging/MONO.entitlements"
[[ "$MODE" != "community" ]] || ENTITLEMENTS="$ROOT/packaging/MONO-community.entitlements"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/mono-verify.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT

FAILURES=0
fail() { FAILURES=$((FAILURES + 1)); echo "  FAILED: $*"; }
plist() { plutil -extract "$1" raw -o - "$APP/Contents/Info.plist" 2>/dev/null || true; }
# 14.0 -> 14000, to compare versions as numbers.
number() { awk -F. '{ print $1 * 1000 + $2 }' <<<"$1"; }

MINIMUM="$(plist LSMinimumSystemVersion)"
MAIN="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
TEAM=""
COUNT=0

while IFS= read -r -d '' path; do
  # `file` lists each architecture of a universal program: the first line is enough.
  [[ "$(file -b "$path" | head -1)" == *Mach-O* ]] || continue
  COUNT=$((COUNT + 1))
  name="${path#"$APP"/}"
  archs="$(lipo -archs "$path")"
  echo "$name [$archs]"
  for arch in arm64 x86_64; do
    [[ " $archs " == *" $arch "* ]] || { fail "$name has no $arch"; continue; }
    # LC_BUILD_VERSION says minos, the older LC_VERSION_MIN_MACOSX says version.
    minos="$(vtool -arch "$arch" -show-build "$path" | awk '$1 == "minos" || $1 == "version" { print $2; exit }')"
    [[ -n "$minos" ]] || { fail "$name ($arch) does not say which macOS it needs"; continue; }
    (( $(number "$minos") <= $(number "$MINIMUM") )) || fail "$name ($arch) needs macOS $minos, MONO promises $MINIMUM"
  done
  [[ "$(LC_ALL=C strings -a - "$path" | grep -c -F "$HOME/" || true)" == "0" ]] || fail "$name holds paths of this Mac's home folder"

  codesign --verify --strict "$path" 2>/dev/null || fail "$name: invalid signature"
  codesign -dvvv "$path" 2> "$SCRATCH/signature" || true
  codesign -d --entitlements - --xml "$path" > "$SCRATCH/entitlements" 2>/dev/null || true
  if [[ "$path" == "$MAIN" ]]; then
    if [[ -s "$SCRATCH/entitlements" ]]; then
      plutil -convert json -o "$SCRATCH/has" "$SCRATCH/entitlements"
      plutil -convert json -o "$SCRATCH/wants" "$ENTITLEMENTS"
      python3 -c 'import json, sys; sys.exit(json.load(open(sys.argv[1])) != json.load(open(sys.argv[2])))' "$SCRATCH/has" "$SCRATCH/wants" \
        || fail "$name: its entitlements are not those of ${ENTITLEMENTS#"$ROOT"/}"
    elif [[ "$MODE" != "rehearsal" ]]; then fail "$name carries no entitlements: Calendar and the players would be refused"; fi
  elif [[ -s "$SCRATCH/entitlements" ]]; then fail "$name carries entitlements it does not need"; fi

  if [[ "$MODE" == "release" ]]; then
    grep -q '^Authority=Developer ID Application: ' "$SCRATCH/signature" || fail "$name: not signed with a Developer ID"
  fi
  if [[ "$MODE" != "rehearsal" ]]; then
    grep -qE '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' "$SCRATCH/signature" || fail "$name: no hardened runtime"
  fi
  if [[ "$MODE" == "release" ]]; then
    grep -q '^Timestamp=' "$SCRATCH/signature" || fail "$name: no secure time stamp"
    team="$(sed -n 's/^TeamIdentifier=//p' "$SCRATCH/signature")"
    [[ -n "$team" && "$team" != "not set" ]] || fail "$name: no team"
    [[ -z "$TEAM" || "$team" == "$TEAM" ]] || fail "$name: signed by the team $team, not $TEAM"
    TEAM="${TEAM:-$team}"
  fi
done < <(find "$APP" -type f -print0)

# Without these the loop would have looked at the wrong place and said nothing.
[[ -f "$MAIN" ]] || fail "no main program"
for needed in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater; do
  [[ -f "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/$needed" ]] || fail "Sparkle's $needed is missing"
done
(( COUNT >= 4 )) || fail "only $COUNT programs were found"
codesign --verify --deep --strict "$APP" 2>/dev/null || fail "the bundle's signature does not hold together"

# What macOS asks the user, and the right to ask it, go together (hardened runtime).
for pair in NSCalendarsFullAccessUsageDescription=com.apple.security.personal-information.calendars \
            NSAppleEventsUsageDescription=com.apple.security.automation.apple-events; do
  [[ -n "$(plist "${pair%%=*}")" ]] || fail "Info.plist has no ${pair%%=*}"
  grep -q "<key>${pair#*=}</key>" "$ENTITLEMENTS" || fail "packaging/MONO.entitlements has no ${pair#*=}"
done
[[ "$(plist CFBundleShortVersionString)" == "$(tr -d '[:space:]' < "$ROOT/VERSION")" ]] || fail "the version is not that of VERSION"
[[ "$(plist CFBundleVersion)" == "$(tr -d '[:space:]' < "$ROOT/BUILD_NUMBER")" ]] || fail "the build number is not that of BUILD_NUMBER"

OWN="$ROOT/packaging/community-certificate.pem"
if [[ "$MODE" == "community" && -s "$OWN" ]]; then
  # Every program by our own certificate: that is what keeps the permissions.
  WANTED="$(openssl x509 -in "$OWN" -outform DER | shasum -a 256 | cut -d' ' -f1)"
  while IFS= read -r -d '' path; do
    [[ "$(file -b "$path" | head -1)" == *Mach-O* ]] || continue
    ( cd "$SCRATCH" && rm -f leaf0 && codesign -d --extract-certificates=leaf "$path" 2>/dev/null || true )
    [[ -f "$SCRATCH/leaf0" && "$(shasum -a 256 "$SCRATCH/leaf0" | cut -d' ' -f1)" == "$WANTED" ]] || fail "${path#"$APP"/} is not signed with packaging/community-certificate.pem"
  done < <(find "$APP" -type f -print0)
fi
if [[ "$MODE" != "rehearsal" ]]; then
  KEY="$(tr -d '[:space:]' < "$ROOT/packaging/sparkle-public-key.txt" 2>/dev/null || true)"
  [[ -n "$KEY" && "$(plist SUPublicEDKey)" == "$KEY" ]] || fail "the update key inside is not that of packaging/sparkle-public-key.txt"
fi

if (( FAILURES )); then echo "$FAILURES problem(s) in $COUNT programs"; exit 1; fi
if [[ "$MODE" == "release" ]]; then echo "$COUNT programs: both architectures, one team, hardened runtime, time stamps, expected entitlements"
elif [[ "$MODE" == "community" ]]; then echo "$COUNT programs: both architectures, valid signatures ($([[ -s "$OWN" ]] && echo "our own certificate" || echo "ad hoc")), hardened runtime, the right update key. Not notarised"
else echo "$COUNT programs: both architectures, valid ad-hoc signatures. Developer ID, hardened runtime, time stamp and entitlements: NOT CHECKED"; fi
