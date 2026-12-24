#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Adds one version to the list of versions (appcast) and signs both the file
# and the list. Publishes nothing: it writes one XML file on this Mac.
#
#   scripts/release/appcast.sh --archive dist/release/<version>-<build>/MONO-<version>.zip \
#       --notes notes.md --channel beta --feed site/public/appcast.xml
#
#   --archive   the zip made by release.sh (or a disk image), final: signed,
#               notarised and stapled first.
#               One byte changed afterwards and nobody can install it.
#   --notes     release notes, Markdown or plain text (no HTML)
#   --channel   stable | beta. One list holds both; only copies on the beta
#               channel see a beta.
#   --feed      the list to extend, or to create. Start from the published
#               one: that is what "the build must grow" is checked against.
#   --version, --build   what you believe you publish. Optional; compared with
#               the application inside the archive.
#   --url       address of the file; by default the GitHub release v<version>
#   --key-file  private key in a file, for tests. By default Sparkle's tool
#               reads it from the login keychain, and macOS asks you.
#   --account   name of that keychain item (default: Sparkle's own, "ed25519")
#
# The application inside the archive is opened and must agree: identifier,
# version, build, macOS 14.0, a valid code signature, and the public key that
# matches the signature just made. See docs/secure-updates.md.

source "$(dirname "$0")/../lib.sh"

ARCHIVE="" NOTES="" CHANNEL="" FEED="" ASKED_VERSION="" ASKED_BUILD="" URL="" KEY=() IS_TEST=0
while [[ $# -gt 0 ]]; do
  [[ $# -ge 2 ]] || die "$1 needs a value (see the top of this file)"
  case "$1" in
    --archive) ARCHIVE="$2" ;; --notes) NOTES="$2" ;; --channel) CHANNEL="$2" ;; --feed) FEED="$2" ;;
    --version) ASKED_VERSION="$2" ;; --build) ASKED_BUILD="$2" ;; --url) URL="$2" ;;
    --key-file) KEY=(--ed-key-file "$2"); IS_TEST=1 ;; --account) KEY=(--account "$2") ;;
    *) die "unknown argument '$1'" ;;
  esac
  shift 2
done
[[ -f "$ARCHIVE" && ( "$ARCHIVE" == *.zip || "$ARCHIVE" == *.dmg ) ]] || die "--archive: a zip or a disk image is needed"
[[ -f "$NOTES" ]] || die "--notes: a file is needed"
[[ "$CHANNEL" == "stable" || "$CHANNEL" == "beta" ]] || die "--channel: stable or beta"
[[ -n "$FEED" ]] || die "--feed: where is the list of versions?"

# The real key signs real releases only: an installed copy accepts whatever it
# signs. A rehearsal, or a file from elsewhere, is refused before it is read.
if (( ! IS_TEST )); then
  MANIFEST="$(dirname "$ARCHIVE")/manifest.json"
  [[ -f "$MANIFEST" ]] || die "no manifest.json beside the archive: only what scripts/release/release.sh made is signed"
  python3 -I - "$MANIFEST" "$(basename "$ARCHIVE")" "$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)" <<'PY' || die "this archive is not one of a real release"
import json, sys
manifest = json.load(open(sys.argv[1]))
ok = manifest.get("distributable") is True and any(
    f.get("name") == sys.argv[2] and f.get("sha256") == sys.argv[3] for f in manifest.get("files", []))
sys.exit(0 if ok else 1)
PY
  NOTARISED="$(plutil -extract notarised raw -o - "$MANIFEST")"
fi

SIGN="$(find "$ROOT/.build" -path '*artifacts*/bin/sign_update' -type f | head -1)"
[[ -x "$SIGN" ]] || die "Sparkle's sign_update not found: run swift package resolve"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-appcast.XXXXXX")"
MOUNT="$WORK/image"
cleanup() {
  if [[ -d "$MOUNT/$APP_NAME.app" ]]; then hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet || true; fi
  # Never through a mounted image: only what is ours, and only once it is out.
  [[ -d "$MOUNT/$APP_NAME.app" ]] || rm -rf "$WORK"
}
trap cleanup EXIT

log "Reading the application inside $(basename "$ARCHIVE")"
mkdir -p "$MOUNT"
if [[ "$ARCHIVE" == *.dmg ]]; then
  hdiutil attach "$ARCHIVE" -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" -quiet || die "the image does not open"
  APP="$MOUNT/$APP_NAME.app"
else
  mkdir -p "$WORK/unpacked"
  ditto -x -k "$ARCHIVE" "$WORK/unpacked" || die "the zip does not open"
  APP="$WORK/unpacked/$APP_NAME.app"
fi
fact() { plutil -extract "$1" raw -o - "$APP/Contents/Info.plist" 2>/dev/null || true; }
IDENTIFIER="$(fact CFBundleIdentifier)"; FOUND_VERSION="$(fact CFBundleShortVersionString)"; BUILD="$(fact CFBundleVersion)"
PUBLIC="$(fact SUPublicEDKey)"; MINIMUM="$(fact LSMinimumSystemVersion)"
[[ "$IDENTIFIER" == "$BUNDLE_ID" ]] || die "the application is '$IDENTIFIER', not $BUNDLE_ID"
[[ -z "$ASKED_VERSION" || "$ASKED_VERSION" == "$FOUND_VERSION" ]] || die "the application is version $FOUND_VERSION, not $ASKED_VERSION"
[[ -z "$ASKED_BUILD" || "$ASKED_BUILD" == "$BUILD" ]] || die "the application is build $BUILD, not $ASKED_BUILD"
[[ "$MINIMUM" == "14.0" ]] || die "the application asks for macOS '$MINIMUM', not 14.0"
[[ -n "$PUBLIC" ]] || die "the application holds no public key: it could never be updated again"
codesign --verify --deep --strict "$APP" || die "the code signature of the application is not valid"
if (( ! IS_TEST )); then
  KIND=community; [[ "$NOTARISED" != "true" ]] || KIND=release
  "$ROOT/scripts/release/verify-app.sh" "$KIND" "$APP" >/dev/null || die "the application is not fit for a release (scripts/release/verify-app.sh $KIND says why)"
  [[ "$KIND" == "community" ]] || xcrun stapler validate -q "$APP" || die "the application carries no notarisation ticket"
fi

log "Signing the file"
SIGNATURE="$("$SIGN" ${KEY[@]+"${KEY[@]}"} -p "$ARCHIVE")" || die "the file could not be signed"
swift "$ROOT/scripts/release/appcast-key.swift" verify "$PUBLIC" "$SIGNATURE" "$ARCHIVE" \
  || die "this private key is not the one MONO expects"

# On a copy: a refusal leaves the list as it was.
NEW="$WORK/appcast.xml"
if [[ -f "$FEED" ]]; then
  swift "$ROOT/scripts/release/appcast-key.swift" feed "$PUBLIC" "$FEED" || die "the present list is not signed with this key"
  cp "$FEED" "$NEW"
fi
python3 -I "$ROOT/scripts/release/appcast.py" --feed "$NEW" --bundle "$IDENTIFIER" --title "$APP_NAME" \
  --link "https://mono.sedra.studio" --version "$FOUND_VERSION" --build "$BUILD" --minimum "$MINIMUM" \
  --url "${URL:-https://github.com/Sesedra/MONO/releases/download/v$FOUND_VERSION/$(basename "$ARCHIVE")}" \
  --length "$(stat -f %z "$ARCHIVE")" --signature "$SIGNATURE" --channel "$CHANNEL" --notes "$NOTES" \
  --date "$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')" || die "the list was not changed"

log "Signing the list"
"$SIGN" ${KEY[@]+"${KEY[@]}"} "$NEW" >/dev/null || die "the list could not be signed"
swift "$ROOT/scripts/release/appcast-key.swift" feed "$PUBLIC" "$NEW" || die "the list is not signed as MONO expects"
mkdir -p "$(dirname "$FEED")"
cp "$NEW" "$FEED"
log "$FEED: $FOUND_VERSION (build $BUILD, $CHANNEL), signed and checked with the application's own key. Nothing was published."
