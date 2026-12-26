#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Two versions of MONO on the same data: the way forward and the way back.
#
#   scripts/dev/versions.sh 0d421f7
#
# Builds the application and the tests of both, then alternates them on one
# invented set of data (Clipboard, Shelf, lyrics, settings). What is checked,
# and by whose code: Tests/MonoAppTests/StoredDataAcrossVersionsTests.swift,
# which is put in the old source as it is.
#
# Isolation: a bundle identifier of its own (<MONO's>.qa), hence preferences
# and a data folder of its own, deleted at the end. Clipboard runs paused: it
# opens its history and records nothing of this Mac. The Island is off, no
# shortcut is taken, nothing is asked of macOS. The user's MONO is never
# launched, addressed or read. The application is a Debug build.

source "$(dirname "$0")/../lib.sh"

OLD="${1:?which older version? a commit}"
TEST_ID="$BUNDLE_ID.qa"
[[ "$TEST_ID" == "studio.sedra.mono.qa" ]] || die "refusing to run: unexpected identifier '$TEST_ID'"
DATA="$HOME/Library/Application Support/$TEST_ID"
WORK="${MONO_VERSIONS_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/mono-versions.XXXXXX")}"
mkdir -p "$WORK"; WORK="$(cd "$WORK" && pwd -P)"
PROBE="Tests/MonoAppTests/StoredDataAcrossVersionsTests.swift"
RUNNING="" PASSED=0 FAILED=0

[[ -z "$(pgrep -f "^$WORK/(old|new).app/Contents/MacOS/$APP_NAME" || true)" ]] || die "a test copy is already running"
[[ ! -e "$DATA" ]] || die "$DATA exists: another run, or one that was cut. Look at it, then remove it"

forget() {
  defaults delete "$TEST_ID" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$TEST_ID.plist"
  rm -rf "$HOME/Library/Application Support/$TEST_ID" "$HOME/Library/Caches/$TEST_ID" \
    "$HOME/Library/HTTPStorages/$TEST_ID" "$HOME/Library/Saved Application State/$TEST_ID.savedState"
}
pid_of() { pgrep -f "^$WORK/$1.app/Contents/MacOS/$APP_NAME" | head -1 || true; }
stop() {
  local p; p="$(pid_of "$1")"
  [[ -n "$p" ]] || return 0
  kill -TERM "$p" 2>/dev/null || true
  for _ in $(seq 1 100); do [[ -z "$(pid_of "$1")" ]] && return 0; sleep 0.1; done
  kill -KILL "$p" 2>/dev/null || true
  return 1
}
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  [[ -z "$RUNNING" ]] || stop "$RUNNING" || true
  sleep 1
  forget
  [[ -n "${MONO_VERSIONS_WORK:-}" ]] || rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

ok()  { PASSED=$((PASSED + 1)); printf '  ok    %s\n' "$*"; }
bad() { FAILED=$((FAILED + 1)); printf '  FAIL  %s\n' "$*"; }
check() { local text="$1"; shift; if "$@"; then ok "$text"; else bad "$text"; fi; }

# ------------------------------------------------------------------ building

tree() { if [[ "$1" == "new" ]]; then echo "$ROOT"; else echo "$WORK/source"; fi; }
lock() { "$ROOT/scripts/dev/build-lock.sh" "$@"; }

if [[ ! -d "$WORK/source" ]]; then
  mkdir -p "$WORK/source"
  git -C "$ROOT" archive "$OLD" | tar -x -C "$WORK/source"
fi
cp "$ROOT/$PROBE" "$WORK/source/$PROBE"
cd "$ROOT"
for version in old new; do
  log "Building $version"
  if [[ ! -d "$WORK/$version.app" ]]; then
    MONO_BUNDLE_ID="$TEST_ID" lock "$(tree "$version")/scripts/build.sh" debug >"$WORK/build-$version.txt" 2>&1 \
      || { tail -20 "$WORK/build-$version.txt" >&2; die "the $version application does not build"; }
    mv "$(tree "$version")/build/Debug/$APP_NAME.app" "$WORK/$version.app"
  fi
  [[ "$(plutil -extract CFBundleIdentifier raw "$WORK/$version.app/Contents/Info.plist")" == "$TEST_ID" ]] || die "not a test copy"
  lock "$(tree "$version")/scripts/test.sh" --filter StoredDataAcrossVersions >"$WORK/test-$version.txt" 2>&1 \
    || { tail -30 "$WORK/test-$version.txt" >&2; die "the $version tests do not build, or fail alone"; }
done

# ------------------------------------------------------------------ steps

# code <old|new> <write|use|check>: that version's own stores.
code() {
  local out="$WORK/step.txt"
  if MONO_DATA_STEP="$2" MONO_DATA_FOLDER="$DATA" MONO_DATA_DOMAIN="$TEST_ID" \
      "$(tree "$1")/scripts/test.sh" --skip-build --ignore-lock --filter givenStep >"$out" 2>&1 && grep -q 'Test run with 1 test.* passed' "$out"
  then ok "code of $1: $2"; else bad "code of $1: $2"; grep -E '✘|error:' "$out" | head -20 || true; fi
}

settings() {
  local module
  defaults write "$TEST_ID" mono.updates.automatic -bool false
  for module in island command windows monitor creative; do defaults write "$TEST_ID" "mono.module.$module.enabled" -bool false; done
  for module in clipboard shelf; do defaults write "$TEST_ID" "mono.module.$module.enabled" -bool true; done
}

marks() { (cd "$DATA" && find Lyrics Shelf Clipboard -type f ! -name '*.sqlite*' ! -name '*.db*' -exec shasum {} + | sort -k 2); }

# app <old|new>: the real application opens the data, and quits.
app() {
  local version="$1" p module line
  [[ "$(defaults read "$TEST_ID" mono.clipboard.paused 2>/dev/null)" == "1" ]] || die "Clipboard is not paused: refusing to launch"
  marks >"$WORK/before.txt"
  defaults read "$TEST_ID" | grep 'mono\.' >"$WORK/settings-before.txt"
  RUNNING="$version"
  open -n -g "$WORK/$version.app" --args -mono.automation.trusted YES
  for _ in $(seq 1 100); do [[ -n "$(pid_of "$version")" ]] && break; sleep 0.1; done
  p="$(pid_of "$version")"
  [[ -n "$p" ]] || { bad "application $version: did not start"; return 0; }
  sleep 3
  check "application $version: has the history open" bash -c "lsof -p $p 2>/dev/null | grep -qF '$TEST_ID/Clipboard/'"
  for module in clipboard shelf; do
    open -g -a "$WORK/$version.app" "mono://module/$module/on"
    line=""
    for _ in $(seq 1 10); do
      line="$(/usr/bin/log show --last 2m --style compact --info --predicate \
        "subsystem == \"$BUNDLE_ID\" AND processID == $p AND eventMessage CONTAINS \"module/$module/on: running\"" 2>/dev/null | grep -F ': running' || true)"
      [[ -n "$line" ]] && break; sleep 1
    done
    check "application $version: $module runs on this data" test -n "$line"
  done
  check "application $version: quits by itself" stop "$version"
  RUNNING=""
  marks >"$WORK/after.txt"
  defaults read "$TEST_ID" | grep 'mono\.' >"$WORK/settings-after.txt"
  check "application $version: files of Shelf, lyrics and images identical" diff "$WORK/before.txt" "$WORK/after.txt"
  check "application $version: settings identical" diff "$WORK/settings-before.txt" "$WORK/settings-after.txt"
}

log "Forward, then back: written by $OLD"
code old write; settings; app old; app new; code new check; code new use; app new; app old
code old check; code old use; code old check; app new; code new check
forget; sleep 1

log "Written by the version of this folder, then back to $OLD"
code new write; settings; app new; app old; code old check; code old use; app old; app new; code new check

printf '\n%s checks passed, %s failed. Two real versions; invented data; nobody at the keyboard.\n' "$PASSED" "$FAILED"
[[ "$FAILED" == 0 ]]
