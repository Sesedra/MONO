#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Installs, upgrades and removes a TEST COPY of MONO with the real Homebrew, from
# a tap in a temporary folder, then leaves Homebrew as it was.
#
#   scripts/release/brew-rehearsal.sh path/to/MONO.app
#
# The cask under test is packaging/homebrew-tap/Casks/mono-suite.rb itself, with
# another token, another application name, another identifier and a local file.
# The copy is never opened, nothing goes to /Applications, no network is used.
# Two things are left out, because they would ask the Mac's user a permission:
# quitting a running application and removing a login item.
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
SOURCE="${1:?usage: brew-rehearsal.sh path/to/MONO.app}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TAP=monorehearsal/tap
TOKEN=mono-suite-rehearsal
NAME="MONO Rehearsal"
ID=studio.sedra.mono.rehearsal
CASK="$TAP/$TOKEN"
TRUST="$HOME/.homebrew"

[[ -d "$SOURCE" ]] || { echo "no application at $SOURCE" >&2; exit 2; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-brew.XXXXXX")"
mkdir "$WORK/apps" "$WORK/tap" "$WORK/tap/Casks"
state() { brew tap; brew list --cask; brew list --formula; }
state > "$WORK/before"
! grep -q "monorehearsal\|$TOKEN" "$WORK/before" || { echo "a previous rehearsal was not cleaned" >&2; exit 2; }
HAD_TRUST=0; [[ -e "$TRUST" ]] && HAD_TRUST=1
DATA=("$HOME/Library/Application Support/$ID" "$HOME/Library/Caches/$ID" "$HOME/Library/Preferences/$ID.plist")
FAKE=""

cleanup() {
  [[ -z "$FAKE" ]] || kill "$FAKE" 2>/dev/null || true
  brew list --cask 2>/dev/null | grep -qx "$TOKEN" && brew uninstall --cask "$CASK" >/dev/null 2>&1 || true
  brew untrust --cask "$CASK" >/dev/null 2>&1 || true
  brew untap "$TAP" >/dev/null 2>&1 || true
  if (( ! HAD_TRUST )); then rm -f "$TRUST/trust.json" "$TRUST/trust.json.lock"; rmdir "$TRUST" 2>/dev/null || true; fi
  local cache; cache="$(brew --cache)"
  find "$cache" \( -name "*$TOKEN*" -o -name "*MONO-rehearsal-*" \) -exec rm -rf {} + 2>/dev/null || true
  rm -rf "${DATA[@]}"
  state > "$WORK/after"
  if diff "$WORK/before" "$WORK/after"; then echo "Homebrew is as it was: same taps, casks and formulae"; else echo "HOMEBREW IS NOT AS IT WAS" >&2; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

version_of() { plutil -extract CFBundleShortVersionString raw "$WORK/apps/$NAME.app/Contents/Info.plist"; }
recorded() { brew list --cask --versions "$TOKEN" | cut -d' ' -f2; }
check() { # what, expected, found
  if [[ "$2" == "$3" ]]; then echo "ok: $1 ($3)"; else echo "FAILED: $1: expected '$2', found '$3'" >&2; exit 1; fi
}
application() { # version, build, folder: a signed test copy
  mkdir -p "$3"
  ditto "$SOURCE" "$3/$NAME.app"
  local plist="$3/$NAME.app/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string "$1" "$plist"
  plutil -replace CFBundleVersion -string "$2" "$plist"
  plutil -replace CFBundleIdentifier -string "$ID" "$plist"
  # Not a second candidate for mono:// links.
  plutil -remove CFBundleURLTypes "$plist"
  codesign --force --sign - "$3/$NAME.app" 2>/dev/null
}
offer() { # version, build: makes the image and puts it in the tap
  application "$1" "$2" "$WORK/image-$2"
  hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/image-$2" -fs HFS+ -format UDZO "$WORK/MONO-rehearsal-$1.dmg"
  local sha; sha="$(shasum -a 256 "$WORK/MONO-rehearsal-$1.dmg" | cut -d' ' -f1)"
  sed -e "s|cask \"mono-suite\"|cask \"$TOKEN\"|" \
      -e "s|^  version .*|  version \"$1,$2\"|" -e "s|^  sha256 .*|  sha256 \"$sha\"|" \
      -e "s|^  url .*|  url \"file://$WORK/MONO-rehearsal-#{version.csv.first}.dmg\"|" \
      -e "s|app \"MONO.app\"|app \"$NAME.app\"|" \
      -e "s|studio\\.sedra\\.mono|$ID|g" -e "s|app\\.mono\\.MONO|$ID.old|g" \
      -e "s|Application Support/MONO\"|Application Support/$ID\"|" \
      -e '/login_item:/d' -e "s|^\\(  uninstall quit:.*\\),\$|\\1|" \
      "$ROOT/packaging/homebrew-tap/Casks/mono-suite.rb" > "$WORK/tap/Casks/$TOKEN.rb"
  git -C "$WORK/tap" add -A
  git -C "$WORK/tap" -c user.name=rehearsal -c user.email=rehearsal@localhost -c commit.gpgsign=false commit -qm "$1"
  if brew tap | grep -qx "$TAP"; then git -C "$(brew --repository "$TAP")" pull -q; fi
}

git -C "$WORK/tap" init -q
offer 0.5.0-beta.1 500
sed -n '/^cask/,$p' "$WORK/tap/Casks/$TOKEN.rb"
brew tap "$TAP" "$WORK/tap"

echo "--- what Homebrew thinks of the cask, without the network"
brew style "$ROOT/packaging/homebrew-tap/Casks/mono-suite.rb"
brew trust --cask "$CASK" >/dev/null
brew audit --cask "$CASK" && echo "ok: brew audit"

echo "--- install"
brew install --cask --appdir="$WORK/apps" "$CASK"
check "installed version" 0.5.0-beta.1 "$(version_of)"
[[ -n "$(xattr -p com.apple.quarantine "$WORK/apps/$NAME.app" 2>/dev/null)" ]] && echo "ok: the copy is quarantined, Gatekeeper will judge it at the first opening"
codesign --verify --deep --strict "$WORK/apps/$NAME.app" && echo "ok: signature intact"
check "nothing to upgrade" "" "$(brew outdated --cask)"

echo "--- upgrade by Homebrew, while an installer of Sparkle waits"
offer 0.5.0-beta.2 501
check "seen as outdated by a plain brew outdated" "$TOKEN" "$(brew outdated --cask --quiet | sed 's|.*/||')"
# A stand-in with the command line of Sparkle's: path, then the identifier.
bash -c "exec -a '$WORK/Autoupdate $ID home' sleep 300" & FAKE=$!
sleep 1
HOMEBREW_CASK_OPTS="--appdir=$WORK/apps" brew upgrade --cask "$CASK"
check "upgraded version" 0.5.0-beta.2 "$(version_of)"
if kill -0 "$FAKE" 2>/dev/null; then echo "FAILED: the waiting installer is still running" >&2; exit 1; fi
FAKE=""; echo "ok: the waiting installer was stopped"

echo "--- MONO updates itself past the cask"
application 0.5.0-beta.3 502 "$WORK/self"
rm -rf "$WORK/apps/$NAME.app"; ditto "$WORK/self/$NAME.app" "$WORK/apps/$NAME.app"
check "Homebrew offers no downgrade" "" "$(brew outdated --cask)"
HOMEBREW_CASK_OPTS="--appdir=$WORK/apps" brew upgrade --cask "$CASK" || true
check "still the newer version, even when the cask is named" 0.5.0-beta.3 "$(version_of)"
offer 0.5.0-beta.3 502
check "the cask catches up: nothing to install" "" "$(brew outdated --cask)"
HOMEBREW_CASK_OPTS="--appdir=$WORK/apps" brew upgrade --cask || true
echo "Homebrew's record now says: $(recorded)"

echo "--- from a beta to the final version"
offer 0.5.0 503
check "seen as outdated" "$TOKEN" "$(brew outdated --cask --quiet | sed 's|.*/||')"
HOMEBREW_CASK_OPTS="--appdir=$WORK/apps" brew upgrade --cask "$CASK"
check "final version" 0.5.0 "$(version_of)"

echo "--- uninstall"
mkdir -p "${DATA[0]}" "${DATA[1]}"; touch "${DATA[2]}"
brew uninstall --cask "$CASK"
[[ ! -e "$WORK/apps/$NAME.app" ]] && echo "ok: the application is gone"
for path in "${DATA[@]}"; do [[ -e "$path" ]] || { echo "FAILED: a plain uninstall removed data" >&2; exit 1; }; done
echo "ok: a plain uninstall keeps the data"
echo "rehearsal finished"
