#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes everything a release of MONO needs, checks it, and publishes nothing.
#
#   scripts/release/release.sh --check       says what is missing; builds nothing
#   scripts/release/release.sh               the real thing: Developer ID, notarised
#   scripts/release/release.sh --community   for the public, without Apple: not
#                                            notarised, said so everywhere
#   scripts/release/release.sh --check --community
#   scripts/release/release.sh --rehearsal   the same path without a Developer ID;
#                                            every file is named UNSIGNED
#
# It stops at the first condition that is not met. Results:
#   dist/release/<version>-<build>/      or   dist/rehearsal/<version>-<build>/
#     MONO-<version>.dmg     for people
#     MONO-<version>.zip     for Sparkle (scripts/release/appcast*.sh signs it)
#     SHA256SUMS, manifest.json, checks.txt, and Apple's notarisation logs
#
# Environment (docs/distribution.md):
#   MONO_COMMUNITY_IDENTITY   SHA-1 of MONO's own certificate (community-identity.sh).
#                         Without it a community release is signed ad hoc, and macOS
#                         takes every update for another application
#   MONO_SIGN_IDENTITY    "Developer ID Application: …", or the SHA-1 of that certificate
#   MONO_NOTARY_PROFILE   profile made by `notarytool store-credentials`, or all three of
#   MONO_NOTARY_KEY, MONO_NOTARY_KEY_ID, MONO_NOTARY_ISSUER   an App Store Connect API key
#
# Real releases contact Apple (time stamp, notary service). Nothing else is contacted.

source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
RELEASE_SCRIPTS="$ROOT/scripts/release"

MODE=release CHECK_ONLY=0
for option in "$@"; do
  case "$option" in
    --check) CHECK_ONLY=1 ;;
    --rehearsal) MODE=rehearsal ;;
    --community) MODE=community ;;
    *) die "unknown option '$option' (use: --check, --community, --rehearsal or nothing)" ;;
  esac
done
CERTIFICATE="$ROOT/packaging/community-certificate.pem"
BUILD="$(build_number)"

# --- Conditions ------------------------------------------------------------
# A rehearsal says what a release would refuse, and goes on.
MISSING=0
unmet() { MISSING=$((MISSING + 1)); printf '\033[31munmet:\033[0m %s\n' "$*" >&2; }
met()   { printf '  ok: %s\n' "$*"; }

NOTARY=()
find_notary() {
  if [[ -n "${MONO_NOTARY_PROFILE:-}" ]]; then
    NOTARY=(--keychain-profile "$MONO_NOTARY_PROFILE")
  elif [[ -n "${MONO_NOTARY_KEY:-}" && -n "${MONO_NOTARY_KEY_ID:-}" && -n "${MONO_NOTARY_ISSUER:-}" ]]; then
    NOTARY=(--key "$MONO_NOTARY_KEY" --key-id "$MONO_NOTARY_KEY_ID" --issuer "$MONO_NOTARY_ISSUER")
  fi
}

log "Conditions of a release"
# These two make no sense in a rehearsal either.
[[ -z "${MONO_EXPERIMENTAL_LYRICS:-}" ]] || die "MONO_EXPERIMENTAL_LYRICS is set: an experimental build is never packaged"
[[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || die "BUILD_NUMBER must hold a positive whole number"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || die "VERSION '$VERSION' is neither x.y.z nor x.y.z-beta.n"
met "version $VERSION, build $BUILD"

COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
DIRTY=false
if [[ -n "$(git -C "$ROOT" status --porcelain)" ]]; then DIRTY=true; unmet "the working tree has changes that are not committed"; else met "clean tree at ${COMMIT:0:12}"; fi

LAST_TAG=""; LAST_BUILD=0
while IFS= read -r tag; do
  [[ "$tag" == "v$VERSION" && "$(git -C "$ROOT" rev-parse "$tag^{commit}")" == "$COMMIT" ]] && continue
  number="$(git -C "$ROOT" show "$tag:BUILD_NUMBER" 2>/dev/null | tr -d '[:space:]' || true)"
  if [[ "$number" =~ ^[0-9]+$ ]] && (( number > LAST_BUILD )); then LAST_BUILD="$number"; LAST_TAG="$tag"; fi
  [[ "$tag" != "v$VERSION" ]] || unmet "the tag $tag exists on another commit: this version is already taken"
done < <(git -C "$ROOT" tag --list 'v*')
if (( BUILD > LAST_BUILD )); then met "build number above every tagged release (${LAST_TAG:-none yet})"
else unmet "build $BUILD is not above $LAST_BUILD ($LAST_TAG): Sparkle would offer nothing"; fi

[[ "$BUNDLE_ID" == "studio.sedra.mono" ]] && met "identifier $BUNDLE_ID" || unmet "the identifier is $BUNDLE_ID, that of a test copy"
grep -q "Licence pending" "$ROOT/Resources/Info.plist" && unmet "Info.plist still says 'Licence pending'" || met "copyright line settled"
[[ -f "$ROOT/LICENSE" ]] && met "LICENSE present" || unmet "there is no LICENSE file"
# build.sh would prefer it to the file: the key of a test in a real release.
[[ -z "${MONO_UPDATE_PUBLIC_KEY+set}" ]] || unmet "MONO_UPDATE_PUBLIC_KEY is set in this shell: unset it"
[[ -s "$ROOT/packaging/sparkle-public-key.txt" ]] && met "public key of the updates present" || unmet "packaging/sparkle-public-key.txt is missing: this version could never be updated"
for key in SUFeedURL SUPublicEDKey; do
  grep -q "<key>$key</key>" "$ROOT/Resources/Info.plist" && met "Info.plist has $key" || unmet "Info.plist has no $key"
done

if [[ "$MODE" == "community" ]]; then
  export MONO_SIGN_STYLE=community MONO_REQUIRE_UPDATE_KEY=1
  if [[ -s "$CERTIFICATE" ]]; then
    WANTED="$(openssl x509 -in "$CERTIFICATE" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
    if [[ "${MONO_COMMUNITY_IDENTITY:-}" == "$WANTED" ]] && security find-identity -p codesigning | grep -q "$WANTED"; then
      met "MONO's own certificate, the one of packaging/community-certificate.pem"
      SIGN_IDENTITY="$WANTED"
    else unmet "MONO_COMMUNITY_IDENTITY must be $WANTED, with its private key in a keychain (scripts/release/community-identity.sh)"; fi
  else
    warn "no certificate of our own: signed ad hoc. macOS will ask for every permission again after every update."
    SIGN_IDENTITY="-"
  fi
  export MONO_SIGN_IDENTITY="$SIGN_IDENTITY"
  met "no Apple certificate and no notarisation: the documents say so"
elif [[ "$SIGN_IDENTITY" == "-" ]]; then
  unmet "MONO_SIGN_IDENTITY is not set"
else
  # One line per valid identity: number) SHA-1 "name".
  FOUND="$(security find-identity -v -p codesigning | grep -F -- "$SIGN_IDENTITY" | head -1 || true)"
  if [[ "$FOUND" == *'"Developer ID Application: '* ]]; then met "Developer ID Application certificate, valid, with its private key"
  elif [[ -n "$FOUND" ]]; then unmet "MONO_SIGN_IDENTITY is not a Developer ID Application certificate"
  else unmet "MONO_SIGN_IDENTITY is in no keychain of this Mac, or is not valid"; fi
fi

find_notary
if [[ "$MODE" == "community" ]]; then :
elif [[ ${#NOTARY[@]} -eq 0 ]]; then
  unmet "no notary credentials (MONO_NOTARY_PROFILE, or MONO_NOTARY_KEY with _KEY_ID and _ISSUER)"
elif [[ "$MODE" == "rehearsal" ]]; then
  met "notary credentials named, not used by a rehearsal"
elif xcrun notarytool history "${NOTARY[@]}" >/dev/null 2>&1; then met "Apple's notary service accepts the credentials"
else unmet "Apple's notary service refuses the credentials, or cannot be reached"; fi

ASSESSMENTS="$(spctl --status 2>&1 || true)"
[[ "$ASSESSMENTS" == "assessments enabled" ]] && met "Gatekeeper is active on this Mac" || unmet "Gatekeeper is not active here: its verdict would mean nothing"

if (( CHECK_ONLY )); then
  (( MISSING == 0 )) && { log "Ready: every condition is met"; exit 0; }
  die "$MISSING condition(s) unmet: no release can be made"
fi
if [[ "$MODE" != "rehearsal" ]]; then
  (( MISSING == 0 )) || die "$MISSING condition(s) unmet: nothing was built. (--rehearsal exercises the path without them.)"
  NAME="$APP_NAME-$VERSION"
  VOLUME="$APP_NAME $VERSION"
  OUT="$DIST_DIR/release/$VERSION-$BUILD"
else
  warn "rehearsal: $MISSING condition(s) unmet. The result is NOT for distribution."
  NAME="$APP_NAME-$VERSION-UNSIGNED-not-for-distribution"
  VOLUME="$APP_NAME $VERSION UNSIGNED"
  OUT="$DIST_DIR/rehearsal/$VERSION-$BUILD"
  # Even with a certificate at hand, a rehearsal never makes something that
  # looks distributable.
  export MONO_SIGN_IDENTITY="-"
  SIGN_IDENTITY="-"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-release.XXXXXX")"
MOUNT=""
cleanup() {
  [[ -z "$MOUNT" ]] || hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
rm -rf "$OUT"
mkdir -p "$OUT"
CHECKS="$OUT/checks.txt"
# Keeps what a check said, and shows it. A failed check stops everything.
record() { "$@" 2>&1 | tee -a "$CHECKS"; }

# --- Application -----------------------------------------------------------
MONO_UNIVERSAL=1 "$ROOT/scripts/build.sh" release
APP="$WORK/$APP_NAME.app"
ditto "$BUILD_DIR/Release/$APP_NAME.app" "$APP"

log "Checking the application"
record "$ROOT/scripts/dev/check-public.sh" "$APP" || die "this build may not be distributed"
record "$RELEASE_SCRIPTS/verify-app.sh" "$MODE" "$APP" || die "the application is not fit for a release"

# Submits one file, waits, keeps Apple's log whatever the answer (Apple advises
# reading it even after a success) and stops unless it was accepted.
notarise() { # file, short name
  local answer="$OUT/notary-$2.json" log_file="$OUT/notary-$2-log.json" id status
  log "Notarising $(basename "$1") (this contacts Apple)"
  # `submit` can end without an error although Apple refused the file.
  xcrun notarytool submit "$1" "${NOTARY[@]}" --wait --timeout 1h --output-format json > "$answer" || warn "notarytool ended with an error"
  id="$(plutil -extract id raw -o - "$answer" 2>/dev/null || true)"
  status="$(plutil -extract status raw -o - "$answer" 2>/dev/null || true)"
  [[ -n "$id" ]] || die "Apple gave no submission number; see $answer"
  xcrun notarytool log "$id" "${NOTARY[@]}" "$log_file" >/dev/null || warn "the log of $id could not be fetched"
  if [[ "$status" != "Accepted" ]]; then
    [[ -f "$log_file" ]] && cat "$log_file" >&2
    die "Apple answered '${status:-nothing}' for $(basename "$1")"
  fi
  echo "notarised: $(basename "$1"), submission $id" | tee -a "$CHECKS"
}

gatekeeper() { # what, arguments of spctl
  local what="$1" verdict; shift
  verdict="$(spctl --assess -vv "$@" 2>&1 || true)"
  # The third line of spctl names the certificate; the team is already checked.
  verdict="$(grep -E ': (accepted|rejected)|^source=' <<<"$verdict" | sed 's|^/.*/||' | tr '\n' ' ')"
  echo "Gatekeeper, $what: $verdict" | tee -a "$CHECKS"
  if [[ "$MODE" == "release" ]]; then
    [[ "$verdict" == *": accepted"* && "$verdict" == *"source=Notarized Developer ID"* ]] || die "Gatekeeper refuses the $what"
  else
    # Not notarised: the user has to agree in System Settings, and is told so.
    [[ "$verdict" == *": rejected"* ]] || die "Gatekeeper was expected to refuse a $what without notarisation, and did not"
  fi
}

if [[ "$MODE" == "release" ]]; then
  # The application first, and by itself: the copy a person drags out of the
  # image must carry its own ticket, or a Mac without network could refuse it.
  ditto -c -k --keepParent "$APP" "$WORK/submission.zip"
  notarise "$WORK/submission.zip" app
  record xcrun stapler staple "$APP" || die "stapling the application failed"
  record xcrun stapler validate "$APP" || die "the application has no valid ticket"
fi
gatekeeper application --type execute "$APP"

# --- Archive for Sparkle ---------------------------------------------------
# A zip and not the disk image: Sparkle has nothing to mount, and the archive is
# made after the stapling, so the installed copy keeps its ticket. `ditto` keeps
# the framework's symbolic links, without which its signature breaks.
ZIP="$OUT/$NAME.zip"
log "Making the update archive"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
mkdir "$WORK/unzipped"
ditto -x -k "$ZIP" "$WORK/unzipped"
same_app() { # copy, what
  diff -r --no-dereference "$APP" "$1" >/dev/null || die "the application in the $2 differs"
  [[ "$(find "$APP" -type l | wc -l)" == "$(find "$1" -type l | wc -l)" ]] || die "the $2 lost symbolic links"
  codesign --verify --deep --strict "$1" || die "the signature of the application in the $2 is broken"
  [[ "$MODE" != "release" ]] || xcrun stapler validate -q "$1" || die "the application in the $2 has no ticket"
  echo "the application in the $2 is identical, with $(find "$1" -type l | wc -l | tr -d ' ') symbolic links and a valid signature" | tee -a "$CHECKS"
}
same_app "$WORK/unzipped/$APP_NAME.app" "update archive"

# --- Disk image ------------------------------------------------------------
DMG="$OUT/$NAME.dmg"
log "Making the disk image"
STAGING="$WORK/image"
mkdir "$STAGING"
ditto "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
# The window: written directly, no Finder is driven and no permission is asked.
python3 "$RELEASE_SCRIPTS/dmg-window.py" "$STAGING/.DS_Store" "$APP_NAME.app" Applications
# Same sources, same dates inside the image.
EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct)}"
find "$STAGING" -exec touch -h -t "$(date -r "$EPOCH" +%Y%m%d%H%M.%S)" {} +
hdiutil create -volname "$VOLUME" -srcfolder "$STAGING" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov -quiet "$DMG"

if [[ "$MODE" == "release" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp --identifier "$BUNDLE_ID.dmg" "$DMG"
  notarise "$DMG" dmg
  record xcrun stapler staple "$DMG" || die "stapling the image failed"
  record xcrun stapler validate "$DMG" || die "the image has no valid ticket"
fi
gatekeeper "disk image" --type open --context context:primary-signature "$DMG"
hdiutil verify -quiet "$DMG" || die "the disk image is damaged"
MOUNT="$WORK/mounted"
mkdir "$MOUNT"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$DMG"
same_app "$MOUNT/$APP_NAME.app" "disk image"
[[ "$(readlink "$MOUNT/Applications")" == "/Applications" ]] || die "the image has no link to Applications"
hdiutil detach -quiet "$MOUNT"
MOUNT=""

# --- Inventory -------------------------------------------------------------
( cd "$OUT" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS && shasum -a 256 -c --quiet SHA256SUMS )
python3 - "$OUT" "$MODE" "$VERSION" "$BUILD" "$COMMIT" "$DIRTY" "$BUNDLE_ID" "$APP" "$NAME" <<'PY'
import hashlib, json, pathlib, re, subprocess, sys
out, mode, version, build, commit, dirty, bundle, app, name = sys.argv[1:]
out, app = pathlib.Path(out), pathlib.Path(app)
def run(*command): return subprocess.run(command, capture_output=True, text=True)
def entry(suffix, role):
    path = out / (name + suffix)
    return {"name": path.name, "role": role, "bytes": path.stat().st_size,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
signature = run("codesign", "-dvv", str(app)).stderr
team = re.search(r"^TeamIdentifier=(\w+)$", signature, re.M)
tickets = {}
for kind in ("app", "dmg"):
    answer = out / f"notary-{kind}.json"
    if answer.exists(): tickets[kind] = json.loads(answer.read_text())["id"]
main = str(app / "Contents/MacOS/MONO")
manifest = {
    "distributable": mode in ("release", "community"),
    "signature": {"release": "developer-id"}.get(mode, "own-certificate" if "Authority=" in signature else "ad-hoc"),
    "notarised": mode == "release",
    "version": version, "build": int(build), "bundleIdentifier": bundle,
    "commit": commit, "uncommittedChanges": dirty == "true",
    "architectures": run("lipo", "-archs", main).stdout.split(),
    "minimumSystemVersion": run("plutil", "-extract", "LSMinimumSystemVersion", "raw", str(app / "Contents/Info.plist")).stdout.strip(),
    "team": team.group(1) if team else None,
    "notarySubmissions": tickets,
    "swift": run("swift", "--version").stdout.splitlines()[0],
    "sdk": run("xcrun", "--show-sdk-version").stdout.strip(),
    "applicationBytes": sum(f.lstat().st_size for f in app.rglob("*") if f.is_file() and not f.is_symlink()),
    "files": [entry(".dmg", "download"), entry(".zip", "sparkle-update")],
}
(out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
PY

log "Done. Nothing was published."
echo "  folder:  $OUT"
sed 's/^/  /' "$OUT/SHA256SUMS"
if [[ "$MODE" == "release" ]]; then
  echo "  next:    sign the .zip for Sparkle on the owner's Mac, then docs/distribution.md"
elif [[ "$MODE" == "community" ]]; then
  echo "  next:    sign the .zip for Sparkle (scripts/release/appcast.sh), then docs/distribution.md"
  warn "not notarised by Apple: on first opening every user must agree in System Settings. The release notes must say so."
else
  warn "UNSIGNED: Gatekeeper refuses these files on every other Mac. Do not hand them out."
fi
