#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the automated test suite.
#
#   scripts/test.sh                 all tests: one build, then four groups at once
#   scripts/test.sh --filter Name   pass extra arguments to `swift test` (one process)
#
# The four groups share no test target, so they do not depend on each other.
# Together they run every target: the last one is "everything but the first
# three", so a new test target cannot be forgotten. MONO_TEST_JOBS bounds the
# compiler's jobs; MONO_TEST_LOGS keeps the full output in a folder.
#
# The suite uses Swift Testing, which ships with the Command Line Tools.
# XCTest is only installed with full Xcode (see docs/testing.md).

source "$(dirname "$0")/lib.sh"

cd "$ROOT"

# With the Command Line Tools alone, the build does not look for the Swift
# Testing macro plugin where the toolchain installs it. Point the compiler at
# it. The path is derived from the active toolchain, so this also works (and
# is harmless) with full Xcode.
TOOLCHAIN_USR="$(dirname "$(dirname "$(xcrun --find swiftc)")")"
TESTING_PLUGINS="$TOOLCHAIN_USR/lib/swift/host/plugins/testing"
FLAGS=()
if [[ -d "$TESTING_PLUGINS" ]]; then
  FLAGS+=(-Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGINS")
fi
# Some versions of SwiftPM (6.3.3) do not add the framework's own folder
# either: "no such module 'Testing'". Same remedy, only for the tools' layout.
DEVELOPER="$(dirname "$TOOLCHAIN_USR")/Library/Developer"
if [[ -d "$DEVELOPER/Frameworks/Testing.framework" ]]; then
  FLAGS+=(-Xswiftc -F -Xswiftc "$DEVELOPER/Frameworks" -Xlinker -F -Xlinker "$DEVELOPER/Frameworks"
          -Xlinker -rpath -Xlinker "$DEVELOPER/Frameworks" -Xlinker -rpath -Xlinker "$DEVELOPER/usr/lib")
fi
[[ -n "${MONO_TEST_JOBS:-}" ]] && FLAGS+=(-j "$MONO_TEST_JOBS")

if [[ $# -gt 0 ]]; then
  log "Running tests"
  set +e
  swift test "${FLAGS[@]}" "$@" 2>&1 | grep -v "ld: warning: search path"
  exit "${PIPESTATUS[0]}"
fi

LOGS="${MONO_TEST_LOGS:-$(mktemp -d)}"
mkdir -p "$LOGS"

log "Building tests"
if ! swift test list "${FLAGS[@]}" >"$LOGS/list.txt" 2>"$LOGS/build.txt"; then
  grep -hE "error:" "$LOGS/build.txt" "$LOGS/list.txt" | sort -u | head -40
  die "the tests do not build (full output in $LOGS)"
fi

# --ignore-lock: the groups only read the build that has just been made.
group() {
  local name="$1"; shift
  swift test --skip-build --ignore-lock "${FLAGS[@]}" "$@" >"$LOGS/$name.txt" 2>&1 &
  local pid=$! code=0 waited=0
  # A hung test is a result, not a wait without end: past the limit the group
  # is stopped and the tests that had started and not finished are named.
  while kill -0 "$pid" 2>/dev/null; do
    if (( waited >= ${MONO_TEST_LIMIT:-180} )); then
      # Where it stands: too slow and blocked look the same from outside.
      local child
      child="$(pgrep -P "$pid" | tail -1 || true)"
      [[ -n "$child" ]] && ps -o time=,%cpu= -p "$child" >"$LOGS/$name.stuck.txt" 2>/dev/null || true
      [[ -n "$child" ]] && sample "$child" 3 -mayDie -file "$LOGS/$name.sample.txt" >/dev/null 2>&1 || true
      pkill -TERM -P "$pid" 2>/dev/null || true
      kill -TERM "$pid" 2>/dev/null || true
      { echo "✘ error: the group did not finish in ${waited} s. Not finished:"
        comm -23 <(sed -nE 's/^◇ Test (.*) started\.$/\1/p' "$LOGS/$name.txt" | sort -u) \
                 <(sed -nE 's/^[✔✘] Test (.*) (passed|failed) after.*/\1/p' "$LOGS/$name.txt" | sed -E 's/ with [0-9]+ test cases$//' | sort -u) \
          | sed 's/^/✘   /'; } >>"$LOGS/$name.txt.hung"
      cat "$LOGS/$name.txt.hung" >>"$LOGS/$name.txt"
      return 124
    fi
    sleep 1; waited=$((waited + 1))
  done
  wait "$pid" || code=$?
  return "$code"
}

# Suites that write real preferences use a domain of their own, named with a
# UUID. macOS leaves an empty file behind each: remove the empty ones and no other.
clean_domains() {
  local uuid='[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}'
  find -E "$HOME/Library/Preferences" -maxdepth 1 -type f \
    -regex ".*/studio\\.sedra\\.mono\\.(qa|tests|wiring)\\.([a-z]+\\.)?$uuid\\.plist" -size -43c -mmin +0 -delete 2>/dev/null || true
}
trap clean_domains EXIT

log "Running tests in four groups (logs in $LOGS)"
NAMES=(island clipboard app-command others)
PIDS=()
group island --filter 'MonoIslandTests\.' & PIDS+=($!)
group clipboard --filter 'MonoClipboardTests\.' & PIDS+=($!)
group app-command --filter 'MonoAppTests\.' --filter 'MonoCommandTests\.' & PIDS+=($!)
group others --skip 'MonoIslandTests\.' --skip 'MonoClipboardTests\.' \
  --skip 'MonoAppTests\.' --skip 'MonoCommandTests\.' & PIDS+=($!)

STATUS=0
TOTAL=0
for i in "${!NAMES[@]}"; do
  code=0
  wait "${PIDS[$i]}" || code=$?
  summary="$(grep -E 'Test run with [0-9]+ tests?' "$LOGS/${NAMES[$i]}.txt" | tail -1 || true)"
  count="$(sed -nE 's/.*Test run with ([0-9]+) tests?.*/\1/p' <<<"$summary")"
  # A group that ran nothing is a failure, whatever it exited with.
  if [[ "$code" -ne 0 || -z "$count" || "$count" -eq 0 ]]; then
    STATUS=1
    grep -E "✘|error:" "$LOGS/${NAMES[$i]}.txt" | head -40 || true
    if [[ -s "$LOGS/${NAMES[$i]}.sample.txt" ]]; then
      echo "processor time and load when stopped: $(cat "$LOGS/${NAMES[$i]}.stuck.txt" 2>/dev/null || true)"
      # The main thread first: most tests of the interface wait for it.
      awk '/Thread_/ { on = /main-thread/ } on' "$LOGS/${NAMES[$i]}.sample.txt" | sed -E 's/^[ +!:|]+//' | cut -c1-160 | tail -45 || true
      grep -E "Thread_|Mono[A-Za-z]*(Tests)?\)" "$LOGS/${NAMES[$i]}.sample.txt" | cut -c1-220 | head -60 || true
      sed -n '/Sort by top of stack/,/Binary Images/p' "$LOGS/${NAMES[$i]}.sample.txt" | head -25 || true
    fi
  fi
  TOTAL=$((TOTAL + ${count:-0}))
  echo "${NAMES[$i]}: exit $code. ${summary:-no summary}"
done
echo "Total: $TOTAL tests"
exit "$STATUS"
