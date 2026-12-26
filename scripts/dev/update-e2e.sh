#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# The proof that MONO updates itself: real copies of the application, a real
# signed list of versions, a server on this Mac, and Sparkle really replacing
# one copy by the other.
#
#   scripts/dev/update-e2e.sh                 build a Debug copy, then everything
#   scripts/dev/update-e2e.sh --app <path>    use this copy, made with the test identifier
#   scripts/dev/update-e2e.sh --pair <A> <B>  two copies really built from two commits,
#       with the test identifier; each keeps its own version and build. Then the
#       way back: A put by hand over B, on the same data
#   MONO_E2E_FROM=<kind> MONO_E2E_TO=<kind>   how A and B are signed: adhoc (default),
#       own (a certificate made for this run, as a community release) or
#       other (a second one: the day MONO changes certificate)
#
# Isolation: the copies have their own identifier (<MONO's>.updatetest), live
# in a temporary folder and use keys made for this run, kept in a file and
# never in the keychain. Everything is removed at the end. The owner's MONO is
# never launched, addressed or read.
#
# What it does not prove: the copies are signed ad hoc and not notarised, so
# Apple's part (Developer ID, Gatekeeper, notarised updates) is not exercised.
# They also differ from a shipped MONO by three lines of Info.plist: the
# address of the feed, the address of the files, and the right to use HTTP,
# because the server has no certificate.
#
# The data of the test copy are invented ones, written before A starts: a
# clipboard history (made by MonoClipboardBench), a Shelf, lyrics. The recording
# of the clipboard is paused, so what is copied on this Mac is never read.

source "$(dirname "$0")/../lib.sh"

OWNER_ID="$BUNDLE_ID"
TEST_ID="$OWNER_ID.updatetest"
SOURCE_APP=""
PAIR_A="" PAIR_B=""
case "${1:-}" in
  "") ;;
  --app) SOURCE_APP="${2:?--app needs a path}" ;;
  --pair) PAIR_A="${2:?--pair needs two paths}"; PAIR_B="${3:?--pair needs two paths}" ;;
  *) die "unknown option '$1' (see the top of this file)" ;;
esac

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/mono-update.XXXXXX")" && pwd -P)"
HOME_FOLDER="$WORK/Applications"
APP="$HOME_FOLDER/$APP_NAME.app"
BIN="$APP/Contents/MacOS/$APP_NAME"
WWW="$WORK/www"
FILES="$WWW/files"
LINES="$WORK/state.log"
REQUESTS="$WORK/requests.log"
SERVER="" PASSED=0 FAILED=0

mkdir -p "$HOME_FOLDER" "$FILES" "$WORK/keys" "$WORK/apps"
chmod 700 "$WORK/keys"
: > "$LINES"; : > "$REQUESTS"

pid() { pgrep -f "^$BIN" 2>/dev/null | head -1 || true; }
stop_app() {
  local p; p="$(pid)"
  [[ -z "$p" ]] && return 0
  kill -TERM "$p" 2>/dev/null || true
  for _ in $(seq 1 50); do [[ -z "$(pid)" ]] && return 0; sleep 0.1; done
  kill -KILL "$p" 2>/dev/null || true
}
stop_server() { [[ -z "$SERVER" ]] || { kill "$SERVER" 2>/dev/null || true; wait "$SERVER" 2>/dev/null || true; SERVER=""; }; }

cleanup() {
  local status=$?
  trap - EXIT INT TERM
  chmod 755 "$HOME_FOLDER" 2>/dev/null || true
  stop_app
  stop_server
  # Fixed suffix: a later edit cannot point this at the owner's data.
  if [[ "$TEST_ID" == *.updatetest ]]; then
    sleep 1
    defaults delete "$TEST_ID" >/dev/null 2>&1 || true
    rm -f "$HOME/Library/Preferences/$TEST_ID.plist"
    rm -rf "$HOME/Library/Caches/$TEST_ID" "$HOME/Library/Application Support/$TEST_ID" \
      "$HOME/Library/HTTPStorages/$TEST_ID" "$HOME/Library/HTTPStorages/$TEST_ID.binarycookies" \
      "$HOME/Library/Saved Application State/$TEST_ID.savedState"
  fi
  if [[ -n "${MONO_E2E_KEEP_LOGS:-}" ]]; then mkdir -p "$MONO_E2E_KEEP_LOGS"; cp "$LINES" "$REQUESTS" "$MONO_E2E_KEEP_LOGS/"; fi
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

ok()   { PASSED=$((PASSED + 1)); printf '  ok    %s\n' "$*"; }
bad()  { FAILED=$((FAILED + 1)); printf '  FAIL  %s\n' "$*"; }
note() { printf '  note  %s\n' "$*"; }
check() { local text="$1"; shift; if "$@"; then ok "$text"; else bad "$text"; fi; }

[[ -z "$(pgrep -f "/$APP_NAME.app/Contents/MacOS/$APP_NAME.*updatetest" || true)" ]] || die "a test copy is already running"

# ------------------------------------------------------------------ copies

fact() { plutil -extract "$2" raw "$1/Contents/Info.plist"; }
A_VERSION=0.5.0-beta.1 A_BUILD=1001 B_VERSION=0.5.0-beta.2 B_BUILD=1002
if [[ -n "$PAIR_A" ]]; then
  [[ "$(fact "$PAIR_B" CFBundleIdentifier)" == "$TEST_ID" ]] || die "$PAIR_B does not have the identifier $TEST_ID"
  ditto "$PAIR_A" "$WORK/base.app"; ditto "$PAIR_B" "$WORK/base-b.app"
  A_VERSION="$(fact "$PAIR_A" CFBundleShortVersionString)" A_BUILD="$(fact "$PAIR_A" CFBundleVersion)"
  B_VERSION="$(fact "$PAIR_B" CFBundleShortVersionString)" B_BUILD="$(fact "$PAIR_B" CFBundleVersion)"
  (( B_BUILD > A_BUILD )) || die "B (build $B_BUILD) is not newer than A (build $A_BUILD)"
  log "A is $A_VERSION ($A_BUILD), B is $B_VERSION ($B_BUILD), as they were built"
elif [[ -z "$SOURCE_APP" ]]; then
  log "Building the test copy"
  MONO_BUNDLE_ID="$TEST_ID" "$ROOT/scripts/build.sh" debug >"$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log" >&2; die "the build failed"; }
  mv "$BUILD_DIR/Debug/$APP_NAME.app" "$WORK/base.app"
else
  ditto "$SOURCE_APP" "$WORK/base.app"
fi
[[ "$(plutil -extract CFBundleIdentifier raw "$WORK/base.app/Contents/Info.plist")" == "$TEST_ID" ]] || die "the copy does not have the identifier $TEST_ID: refusing to run it"
SIGN="$(find "$ROOT/.build" -path '*artifacts*/bin/sign_update' -type f | head -1)"
[[ -x "$SIGN" ]] || die "Sparkle's sign_update not found"

# Sparkle's generate_keys only writes to the keychain. A key is 32 random
# bytes: these are made here, in a file, for this run.
cat > "$WORK/key.swift" <<'S'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
FileManager.default.createFile(atPath: CommandLine.arguments[1], contents: Data(key.rawRepresentation.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600])
print(key.publicKey.rawRepresentation.base64EncodedString())
S
PUBLIC="$(swift "$WORK/key.swift" "$WORK/keys/right")"
swift "$WORK/key.swift" "$WORK/keys/wrong" >/dev/null

# The server: files, one line per request, and two ways to misbehave.
cat > "$WORK/server.py" <<'S'
import http.server, os, sys, time
root, port_file, log, port = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(log, "a") as f: f.write("%s %s\n" % (self.path, dict(self.headers.items())))
        path = os.path.normpath(root + self.path)
        if not path.startswith(root + "/") or not os.path.isfile(path): return self.send_error(404)
        data = open(path, "rb").read()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Set-Cookie", "seen=1; Max-Age=99999")
        self.end_headers()
        archive = path.endswith(".zip")
        if archive and os.path.exists(root + "/cut"):
            self.wfile.write(data[:len(data) // 2]); self.wfile.flush(); self.connection.close(); return
        if archive and os.path.exists(root + "/slow"):
            for i in range(0, len(data), 65536):
                try: self.wfile.write(data[i:i + 65536])
                except OSError: return
                time.sleep(0.2)
            return
        self.wfile.write(data)
    def log_message(self, *a): pass
server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
with open(port_file, "w") as f: f.write(str(server.server_port))
server.serve_forever()
S
PORT=0
start_server() {
  rm -f "$WORK/port"
  python3 -I "$WORK/server.py" "$WWW" "$WORK/port" "$REQUESTS" "$PORT" 2>/dev/null &
  SERVER=$!
  for _ in $(seq 1 50); do [[ -s "$WORK/port" ]] && break; sleep 0.1; done
  PORT="$(cat "$WORK/port")"
}
start_server
BASE="http://127.0.0.1:$PORT"

# Certificates of this run, in a keychain of this run, seen through a home
# folder of this run: the user's keychains and their list are not touched.
identity() { # own | other -> prints the SHA-1
  local folder="$WORK/identity"; mkdir -p "$folder/Library/Keychains" "$folder/Library/Preferences"
  if [[ ! -f "$folder/$1.sha" ]]; then
    printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=MONO test %s\n[e]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$1" > "$folder/$1.cnf"
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config "$folder/$1.cnf" -keyout "$folder/$1.key" -out "$folder/$1.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$folder/$1.key" -in "$folder/$1.pem" -out "$folder/$1.p12" -passout pass:test
    ( export HOME="$folder"; keychain="$folder/test.keychain-db"
      [[ -f "$keychain" ]] || { security create-keychain -p test "$keychain"; security list-keychains -d user -s "$keychain"; }
      security unlock-keychain -p test "$keychain"
      security import "$folder/$1.p12" -k "$keychain" -P test -T /usr/bin/codesign
      security set-key-partition-list -S apple-tool:,apple: -s -k test "$keychain" ) >/dev/null 2>&1
    /usr/bin/openssl x509 -in "$folder/$1.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$folder/$1.sha"
  fi
  cat "$folder/$1.sha"
}
sign_copy() { # kind, application
  local sha="-" item inside="$2/Contents/Frameworks/Sparkle.framework"
  [[ "$1" == "adhoc" ]] || sha="$(identity "$1")"
  for item in "$inside/Versions/B/Autoupdate" "$inside/Versions/B/Updater.app" "$inside" "$2"; do
    if [[ "$1" == "adhoc" ]]; then codesign --force --sign - "$item" 2>/dev/null
    else
      local rights=(); [[ "$item" != "$2" ]] || rights=(--entitlements "$ROOT/packaging/MONO-community.entitlements")
      HOME="$WORK/identity" codesign --force --options runtime --timestamp=none --sign "$sha" ${rights[@]+"${rights[@]}"} "$item" 2>/dev/null
    fi || die "the test copy could not be signed ($1)"
  done
}

# make <name> <version> <build>: an application and its archive, a zip as
# scripts/release/release.sh makes.
make() {
  local app="$WORK/apps/$1/$APP_NAME.app" plist base="$WORK/base.app"
  [[ "$1" != "b" || -z "$PAIR_B" ]] || base="$WORK/base-b.app"
  mkdir -p "$WORK/apps/$1"
  ditto "$base" "$app"
  plist="$app/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string "$2" "$plist"
  plutil -replace CFBundleVersion -string "$3" "$plist"
  plutil -replace SUPublicEDKey -string "$PUBLIC" "$plist"
  plutil -replace SUFeedURL -string "$BASE/appcast.xml" "$plist"
  plutil -replace MonoUpdateArchives -string "$BASE/files/" "$plist"
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsArbitraryLoads":true}' "$plist"
  local kind="${MONO_E2E_TO:-adhoc}"
  [[ "$1" == "b" ]] || kind="${MONO_E2E_FROM:-adhoc}"
  sign_copy "$kind" "$app"
  codesign --verify --deep --strict "$app" || die "the test copy is not validly signed"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$FILES/$1.zip"
}
log "Making three versions"
make old 0.4.0 $((A_BUILD - 1))
make a "$A_VERSION" "$A_BUILD"
make b "$B_VERSION" "$B_BUILD"
printf -- '- The second version.\n' > "$WORK/notes.md"

# list <feed> <name> <channel>: through the release script itself.
list() {
  MONO_BUNDLE_ID="$TEST_ID" "$ROOT/scripts/release/appcast.sh" --archive "$FILES/$2.zip" --notes "$WORK/notes.md" \
    --channel "$3" --feed "$1" --url "$BASE/files/$2.zip" --key-file "$WORK/keys/right" >"$WORK/appcast.log" 2>&1
}
log "Making the lists of versions with scripts/release/appcast.sh"
list "$WORK/older.xml" old stable || { cat "$WORK/appcast.log"; die "appcast.sh failed"; }
cp "$WORK/older.xml" "$WORK/good.xml"
list "$WORK/good.xml" b beta || { cat "$WORK/appcast.log"; die "appcast.sh failed"; }
cp "$WORK/good.xml" "$WORK/again.xml"
if list "$WORK/again.xml" a beta; then bad "a build that does not grow was accepted"; else ok "appcast.sh refuses a build that does not grow"; fi
check "and leaves the list as it was" cmp -s "$WORK/good.xml" "$WORK/again.xml"
if MONO_BUNDLE_ID="$TEST_ID" "$ROOT/scripts/release/appcast.sh" --archive "$FILES/b.zip" --notes "$WORK/notes.md" --channel beta \
  --feed "$WORK/other.xml" --key-file "$WORK/keys/wrong" >/dev/null 2>&1; then bad "a wrong private key was accepted"; else ok "appcast.sh refuses a private key that is not the application's"; fi

# variant <file> <python expression on s>: a changed list, signed again with the right key.
variant() {
  python3 -I - "$WORK/good.xml" "$1" "$2" <<'S'
import sys
s = open(sys.argv[1], encoding="utf-8").read().split("<!-- sparkle-signatures:")[0]
t = eval(sys.argv[3])
assert t != s, "the variant changes nothing"
open(sys.argv[2], "w", encoding="utf-8").write(t)
S
  "$SIGN" --ed-key-file "$WORK/keys/right" "$1" >/dev/null
}
RIGHT_SIGNATURE="$("$SIGN" --ed-key-file "$WORK/keys/right" -p "$FILES/b.zip")"
WRONG_SIGNATURE="$("$SIGN" --ed-key-file "$WORK/keys/wrong" -p "$FILES/b.zip")"
variant "$WORK/wrong-signature.xml" "s.replace('$RIGHT_SIGNATURE', '$WRONG_SIGNATURE')"
variant "$WORK/elsewhere.xml" "s.replace('/files/b.zip', '/elsewhere/b.zip')"
variant "$WORK/other-product.xml" "s.replace('$TEST_ID', 'com.example.other')"
variant "$WORK/no-signature.xml" "s.replace('sparkle:edSignature=\"$RIGHT_SIGNATURE\"', '')"
sed 's/The second version/The second Version/' "$WORK/good.xml" > "$WORK/altered.xml"
python3 -I -c "import sys; s=open(sys.argv[1]).read(); open(sys.argv[2],'w').write(s.split('<!-- sparkle-signatures:')[0])" "$WORK/good.xml" "$WORK/unsigned.xml"
cp "$FILES/b.zip" "$WORK/b.good"

# ------------------------------------------------------------------ driving

prefer() { defaults write "$TEST_ID" "$@"; }
consent() { prefer mono.connected.updates.agreed -int 2; }
settings() {
  defaults delete "$TEST_ID" >/dev/null 2>&1 || true
  prefer mono.app.hasCompletedOnboarding -bool true
  # Each check is asked for below; and no module, no shortcut on this Mac.
  prefer mono.updates.automatic -bool false
  local module
  for module in island clipboard command windows monitor shelf creative; do prefer "mono.module.$module.enabled" -bool false; done
}
install_a() { stop_app; rm -rf "$APP"; ditto "$WORK/apps/a/$APP_NAME.app" "$APP"; }
launch() {
  [[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == "$TEST_ID" ]] || die "not the test copy"
  open -n -g "$APP" --args -mono.automation.trusted YES -mono.automation.report "$LINES"
  for _ in $(seq 1 100); do [[ -n "$(pid)" ]] && break; sleep 0.1; done
  [[ -n "$(pid)" ]] || die "the test copy did not start"
  sleep 2.5
}
press() { open -g -a "$APP" "mono://diagnostics/update?do=$1"; }
count_lines() { grep -c 'update diagnostics: ' "$LINES" || true; }
STATE=""
state() {
  local before; before="$(count_lines)"
  press "${1:-state}"
  STATE=""
  for _ in $(seq 1 40); do
    if (( $(count_lines) > before )); then STATE="$(grep 'update diagnostics: ' "$LINES" | tail -1 | sed 's/.*update diagnostics: //')"; return 0; fi
    sleep 0.1
  done
  return 1
}
# wait_for <text> [tries]: until the state holds it.
wait_for() {
  for _ in $(seq 1 "${2:-25}"); do
    state && [[ "$STATE" == *"$1"* ]] && return 0
    sleep 0.3
  done
  echo "        last state: $STATE"
  return 1
}
build_on_disk() { plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist"; }
is_a() { [[ "$(build_on_disk)" == "$A_BUILD" ]] && codesign --verify --deep --strict "$APP" 2>/dev/null; }
no_installer() { ! pgrep -f "$TEST_ID" >/dev/null 2>&1; }
serve() { cp "$WORK/$1" "$WWW/appcast.xml"; }
requests() { grep -c . "$REQUESTS" || true; }

# ------------------------------------------------------------------ data

DATA="$HOME/Library/Application Support/$TEST_ID"
BOX=7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11 ORPHAN=8B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11
SONG=0000000000000000000000000000000000000000000000000000000000000000
seed_data() {
  rm -rf "$DATA"; mkdir -p "$DATA/Shelf/Files/$BOX" "$DATA/Lyrics"
  ditto "$WORK/seed/items-60" "$DATA/Clipboard"
  printf 'made for the test' > "$DATA/Shelf/Files/$BOX/a.txt"
  printf '{"version":1,"items":[{"id":"%s","name":"a.txt","kind":"document","byteCount":17,"source":{"owned":{"box":"%s","fileName":"a.txt"}},"addedAt":780000000}]}' "$BOX" "$BOX" > "$DATA/Shelf/index.json"
  printf '[00:01.00]One\n[00:02.00]Two\n' > "$DATA/Lyrics/$SONG.lrc"; printf -- '-250' > "$DATA/Lyrics/$SONG.shift"
  prefer mono.module.clipboard.enabled -bool true
  prefer mono.clipboard.paused -bool true
  prefer mono.clipboard.maxAgeDays -int 0
  prefer mono.module.shelf.enabled -bool true
  # No shortcut taken from whoever uses this Mac.
  prefer mono.shortcut.clipboard.showHistory -string none
  prefer mono.shortcut.shelf.toggle -string none
}
# A box the list does not name: a Shelf that was really opened sweeps it.
drop_orphan() { mkdir -p "$DATA/Shelf/Files/$ORPHAN"; touch "$DATA/Shelf/Files/$ORPHAN/orphan.txt"; }
# Every row, every file, by content. SQLite's own files change by being opened.
digest_data() {
  sqlite3 -readonly "$DATA/Clipboard/clipboard.sqlite" "SELECT * FROM items ORDER BY id; SELECT item_id, hex(rtf), hex(html) FROM rich ORDER BY item_id;" | shasum -a 256
  sqlite3 -readonly "$DATA/Clipboard/clipboard.sqlite" "SELECT count(*) || ' items, ' || (SELECT count(*) FROM rich) || ' with rich text' FROM items; PRAGMA integrity_check; PRAGMA user_version;"
  ( cd "$DATA" && find . -type f ! -name 'clipboard.sqlite*' ! -name .DS_Store -exec shasum -a 256 {} + | LC_ALL=C sort -k 2 )
}
preferences() { defaults read "$TEST_ID" | grep -vE 'mono\.updates\.|"?SU|NS'; }
opened_data() { # the running copy holds the history open, and swept the Shelf
  for _ in $(seq 1 50); do
    lsof -a -p "$(pid)" -Fn 2>/dev/null | grep -qF "$TEST_ID/Clipboard/clipboard.sqlite" && [[ ! -e "$DATA/Shelf/Files/$ORPHAN" ]] && return 0
    sleep 0.2
  done
  return 1
}
log "Inventing a clipboard history, a Shelf and lyrics"
swift run --package-path "$ROOT" MonoClipboardBench "$WORK/seed" --counts 60 >"$WORK/seed.log" 2>&1 || { tail -5 "$WORK/seed.log" >&2; die "the invented history was not made"; }

# ------------------------------------------------------------------ refusals

log "Without agreement"
settings; install_a; serve good.xml; launch
state check; sleep 1.5; state || true
check "nothing is checked" test "${STATE#*idle, allowed false, configured true, checked false}" != "$STATE"
check "the server saw nobody" test "$(requests)" = 0
stop_app; consent; launch

log "The list of versions"
stop_server
state check; check "server absent: said, nothing installed" wait_for "failed feedUnreadable"
start_server
rm -f "$WWW/appcast.xml"
state check; check "no list at the address (404, as before the first one is published): said, nothing installed" wait_for "failed feedUnreadable"
for case in "altered.xml:altered after signing" "unsigned.xml:not signed" "other-product.xml:signed, for another product" "elsewhere.xml:signed, file at an undeclared place"; do
  serve "${case%%:*}"
  state check; check "${case#*:}: refused" wait_for "failed feedUnreadable"
done
serve older.xml
state check; check "an older version is not offered" wait_for "upToDate"

log "The file"
serve good.xml
state check; check "the next version is offered, not downloaded" wait_for "available $B_BUILD"
check "no file was asked for" test "$(grep -c '\.zip' "$REQUESTS" || true)" = 0
python3 -I - "$FILES/b.zip" <<'S'
import sys
with open(sys.argv[1], "r+b") as f:
    f.seek(100000); byte = f.read(1); f.seek(100000); f.write(bytes([byte[0] ^ 1]))
S
state download; check "one bit changed: refused" wait_for "failed badSignature $B_BUILD" 60
cp "$WORK/b.good" "$FILES/b.zip"
serve wrong-signature.xml
state download; check "signed with another key: refused" wait_for "failed badSignature $B_BUILD" 60
serve no-signature.xml
state download; check "a file without a signature, in a list that is signed: refused" wait_for "failed badSignature $B_BUILD" 60
serve good.xml
state check; wait_for "available $B_BUILD" >/dev/null || true
touch "$WWW/cut"
state download; check "download cut halfway: said" wait_for "failed downloadFailed $B_BUILD" 60
rm "$WWW/cut"
chmod 555 "$HOME_FOLDER"
state download; check "a folder it may not write to: said before downloading" wait_for "failed notInstallable $B_BUILD"
chmod 755 "$HOME_FOLDER"
check "after all this, version A is intact" is_a
state download; check "asked again, the whole file is verified and waits" wait_for "ready $B_BUILD" 80
check "version A still runs, nothing was installed" is_a

log "Leaving without installing"
press quit
for _ in $(seq 1 100); do [[ -z "$(pid)" ]] && break; sleep 0.1; done
check "MONO quits" test -z "$(pid)"
sleep 4
check "quitting while it waits installs nothing" is_a
check "and leaves no installer behind" no_installer
launch
check "the offer is remembered" wait_for "available $B_BUILD"
touch "$WWW/slow"
state download; check "download running" wait_for "downloading $B_BUILD"
state cancel; check "cancelled: back to the offer" wait_for "available $B_BUILD"
state download; check "download running again" wait_for "downloading $B_BUILD"
state withdraw; check "agreement withdrawn: stopped and forgotten" wait_for "idle, allowed false, configured true, checked false, exchanges []"
sleep 1
rm "$WWW/slow"
stop_app
LEFT="$(defaults read "$TEST_ID" 2>/dev/null | grep -E '^ +"?(SU|mono\.updates\.(known|lastCheck|announced|skipped)|mono\.connected)' || true)"
check "nothing learnt is left in the preferences" test -z "$LEFT"
[[ -z "$LEFT" ]] || echo "$LEFT"

# ------------------------------------------------------------------ the update

log "From A to B"
settings; consent
prefer mono.app.appearance -string dark
prefer mono.test.marker -string "written by A"
seed_data; drop_orphan
launch
check "A opens the history and the Shelf" opened_data
digest_data > "$WORK/data-before.txt"
state check; check "offered" wait_for "available $B_BUILD"
state download; check "ready" wait_for "ready $B_BUILD" 80
OLD_PID="$(pid)"
preferences > "$WORK/before.txt"
drop_orphan
press install
for _ in $(seq 1 300); do [[ "$(build_on_disk 2>/dev/null || true)" == "$B_BUILD" && -n "$(pid)" && "$(pid)" != "$OLD_PID" ]] && break; sleep 0.1; done
check "version B is in the place of A" test "$(build_on_disk)" = "$B_BUILD"
check "its code signature is valid (${MONO_E2E_TO:-adhoc})" codesign --verify --deep --strict "$APP"
# What macOS keeps a permission by: does B satisfy the requirement of A?
REQUIREMENT="$(codesign -d -r- "$WORK/apps/a/$APP_NAME.app" 2>/dev/null | sed 's/^.*=> //')"
if codesign --verify -R="$REQUIREMENT" "$APP" 2>/dev/null; then SAME=yes; else SAME=no; fi
if [[ "${MONO_E2E_FROM:-adhoc}" == "own" && "${MONO_E2E_TO:-adhoc}" == "own" ]]; then
  check "to macOS B is the same application as A: permissions are kept" test "$SAME" = yes
else note "from ${MONO_E2E_FROM:-adhoc} to ${MONO_E2E_TO:-adhoc}: to macOS, B is the same application as A: $SAME"; fi
note "quarantine mark on the installed B: $(xattr -p com.apple.quarantine "$APP" 2>/dev/null || echo none)"
check "it is the one that was signed, file for file" diff -r --no-dereference "$WORK/apps/b/$APP_NAME.app" "$APP"
check "MONO opened again by itself" test -n "$(pid)" -a "$(pid)" != "$OLD_PID"
sleep 3
preferences > "$WORK/after.txt"
check "B opens the history and the Shelf" opened_data
digest_data > "$WORK/data-after.txt"
check "every row and every file of the data is the same ($(grep ' items, ' "$WORK/data-after.txt"), $(grep -c '  \./' "$WORK/data-after.txt") files)" diff "$WORK/data-before.txt" "$WORK/data-after.txt"
check "the preferences of A are intact in B" diff "$WORK/before.txt" "$WORK/after.txt"
check "including the marker" test "$(defaults read "$TEST_ID" mono.test.marker)" = "written by A"
BEFORE="$(requests)"
# Opened by Sparkle, without the automation argument: it must ignore this.
press check; sleep 4
check "a copy not launched for automation ignores the test commands: the server saw nothing" test "$(requests)" = "$BEFORE"
stop_app; launch
state check; check "B is up to date, and the agreement still holds" wait_for "build $B_BUILD, upToDate, allowed true"

# ------------------------------------------------------------------ the way back

log "The way back: A put by hand over B, on the data B used"
# B writes a preference of its own, as a person would have.
open -g -a "$APP" "mono://module/monitor/on"; sleep 1
check "B kept a change of its own" test "$(defaults read "$TEST_ID" mono.module.monitor.enabled)" = 1
preferences > "$WORK/before.txt"; digest_data > "$WORK/data-before.txt"
stop_app; install_a; drop_orphan; launch
check "version A is in the place of B" is_a
check "A opens the history and the Shelf again" opened_data
sleep 1; preferences > "$WORK/after.txt"; digest_data > "$WORK/data-after.txt"
check "the preferences are the same, the change made in B included" diff "$WORK/before.txt" "$WORK/after.txt"
check "every row and every file of the data is the same" diff "$WORK/data-before.txt" "$WORK/data-after.txt"
check "nothing was put aside as unreadable" test -z "$(find "$DATA" -name '*aside*' -o -name '*corrupt*'; defaults read "$TEST_ID" | grep -i aside || true)"
state check; check "and A is offered B again" wait_for "available $B_BUILD"
stop_app

# ------------------------------------------------------------------ for the record

log "Killed while an update waits"
install_a; launch
state check; wait_for "available $B_BUILD" >/dev/null || true
state download; wait_for "ready $B_BUILD" 80 || true
kill -KILL "$(pid)"; sleep 5
if [[ "$(build_on_disk)" == "$B_BUILD" ]]; then
  note "a MONO killed by force while the verified update waits: Sparkle installs it, without opening it"
else
  note "a MONO killed by force while the verified update waits: nothing is installed"
fi

log "What the server saw"
sed -E 's/^([^ ]+) .*/\1/' "$REQUESTS" | sort | uniq -c
echo "  headers of the list:  $(grep '^/appcast.xml' "$REQUESTS" | tail -1 | cut -d' ' -f2-)"
echo "  headers of the file:  $(grep '\.zip' "$REQUESTS" | tail -1 | cut -d' ' -f2-)"
check "no cookie was ever sent back" test "$(grep -ci "'cookie'" "$REQUESTS" || true)" = 0
echo
echo "$PASSED passed, $FAILED failed. Signatures: ${MONO_E2E_FROM:-adhoc} to ${MONO_E2E_TO:-adhoc}. Not exercised: Developer ID, notarisation, Gatekeeper."
[[ "$FAILED" == 0 ]]
