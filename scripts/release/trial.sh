#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes what is needed to try, on another Mac and over the real Internet, the
# two things no script can: opening a downloaded MONO that Apple has not
# notarised, and updating it from one version to the next.
#
#   scripts/release/trial.sh <address> <folder>
#   scripts/release/trial.sh https://mono.sedra.studio/trial /tmp/trial
#
# The folder receives MONO-trial.dmg (version A), b.zip and appcast.xml
# (version B). Put its contents at the address, open the address of the image
# in a browser on the other Mac, install, open, then update from MONO Control.
# Publishes nothing itself.
#
# The trial has its own identifier, preferences and data (<MONO's>.trial) and
# an update key made for this run and thrown away: it can never be taken for a
# release, nor update one. It is signed as a community release would be.
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
BASE="${1:?usage: trial.sh <https address> <empty folder>}"; BASE="${BASE%/}"
OUT="${2:?usage: trial.sh <https address> <empty folder>}"
[[ "$BASE" =~ ^https://[a-z0-9.-]+(/[A-Za-z0-9._-]+)*$ ]] || die "an https address is needed"
mkdir -p "$OUT"; [[ -z "$(ls -A "$OUT")" ]] || die "not an empty folder: $OUT"
OUT="$(cd "$OUT" && pwd -P)"
ID="$BUNDLE_ID.trial"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-trial.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT

log "Building the trial, universal"
MONO_BUNDLE_ID="$ID" MONO_UNIVERSAL=1 MONO_SIGN_IDENTITY="-" "$ROOT/scripts/build.sh" release > "$WORK/build.log" 2>&1 || { tail -5 "$WORK/build.log" >&2; die "the build failed"; }
mv "$BUILD_DIR/Release/$APP_NAME.app" "$WORK/base.app"
cat > "$WORK/key.swift" <<'S'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
FileManager.default.createFile(atPath: CommandLine.arguments[1], contents: Data(key.rawRepresentation.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600])
print(key.publicKey.rawRepresentation.base64EncodedString())
S
PUBLIC="$(swift "$WORK/key.swift" "$WORK/key")"
SHA="${MONO_COMMUNITY_IDENTITY:--}"
make() { # name, version, build
  local app="$WORK/$1/$APP_NAME.app" plist item inside
  mkdir "$WORK/$1"; ditto "$WORK/base.app" "$app"; plist="$app/Contents/Info.plist"; inside="$app/Contents/Frameworks/Sparkle.framework"
  plutil -replace CFBundleShortVersionString -string "$2" "$plist"
  plutil -replace CFBundleVersion -string "$3" "$plist"
  plutil -replace SUPublicEDKey -string "$PUBLIC" "$plist"
  plutil -replace SUFeedURL -string "$BASE/appcast.xml" "$plist"
  plutil -replace MonoUpdateArchives -string "$BASE/" "$plist"
  for item in "$inside/Versions/B/Autoupdate" "$inside/Versions/B/Updater.app" "$inside" "$app"; do
    local rights=(); [[ "$item" != "$app" ]] || rights=(--entitlements "$ROOT/packaging/MONO-community.entitlements")
    codesign --force --options runtime --timestamp=none --sign "$SHA" ${rights[@]+"${rights[@]}"} "$item" 2>/dev/null || die "the trial could not be signed with $SHA"
  done
  codesign --verify --deep --strict "$app" || die "the trial is not validly signed"
}
# Always above an earlier trial: minutes since 2026.
FIRST=$(( ($(date +%s) - 1767225600) / 60 ))
make a "$VERSION" "$FIRST"; make b "${VERSION%.*}.$(( ${VERSION##*.} + 1 ))" "$((FIRST + 1))"
mkdir "$WORK/image"; ditto "$WORK/a/$APP_NAME.app" "$WORK/image/$APP_NAME.app"; ln -s /Applications "$WORK/image/Applications"
hdiutil create -volname "$APP_NAME trial" -srcfolder "$WORK/image" -fs HFS+ -format UDZO -quiet "$OUT/MONO-trial.dmg"
ditto -c -k --sequesterRsrc --keepParent "$WORK/b/$APP_NAME.app" "$OUT/b.zip"
printf -- '- This is version B of the trial. If you read this in MONO, the list of versions was received and its signature is right.\n' > "$WORK/notes.md"
MONO_BUNDLE_ID="$ID" "$ROOT/scripts/release/appcast.sh" --archive "$OUT/b.zip" --notes "$WORK/notes.md" --channel beta \
  --feed "$OUT/appcast.xml" --url "$BASE/b.zip" --key-file "$WORK/key" >"$WORK/appcast.log" 2>&1 || { cat "$WORK/appcast.log" >&2; die "the list was not made"; }
ls -l "$OUT" | awk 'NR > 1 { print "  " $5, $9 }'
log "To be placed at $BASE. Signature: $([[ "$SHA" == "-" ]] && echo "ad hoc" || echo "our own certificate")"
