#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Drives the measurement copy of MONO by hand, one step at a time, for
# exploration with sample, vmmap, heap and friends. scripts/perf.sh is the
# full, unattended campaign; this is the same isolation in small pieces.
#
#   scripts/dev/bench.sh build           build the copy
#   scripts/dev/bench.sh launch [args…]  start it (extra args go to `open`, e.g. --env X=Y)
#   scripts/dev/bench.sh pid             its process id
#   scripts/dev/bench.sh state           open | rest | hidden | unknown, and the window
#   scripts/dev/bench.sh url <mono://…>  send it a command
#   scripts/dev/bench.sh open|close      toggle until the Island is open (pinned) / at rest
#   scripts/dev/bench.sh cpu [n]         average and max CPU over n samples of 2 s (default 15)
#   scripts/dev/bench.sh mem             RSS and physical footprint
#   scripts/dev/bench.sh sample <s> <f>  call graph of <s> seconds into file <f>
#   scripts/dev/bench.sh player <playing|paused|stopped>   one synthetic player notification
#   scripts/dev/bench.sh widgets <id,…|all>   which widgets are enabled at the next launch
#   scripts/dev/bench.sh stop            quit it
#
# MONO_BENCH_VARIANT chooses which copy `build` makes and `launch` starts:
#   release (default)  what ships: optimised, stripped. Quote CPU figures from this one.
#   symbols            the same code, not stripped: `sample` names MONO's own functions.
#   debug              not optimised, with the MonoProbe counters (MONO_PROBE=/path).
# Only one copy runs at a time, whatever its variant.
# MONO_BENCH_REPORT names an existing file the launched copy writes its
# measurement lines to (`mono://diagnostics/hand`, `/update`).
#
# The copy has the bundle identifier studio.sedra.mono.bench: its own preferences
# domain and, through a launch argument, its own clipboard folder. The
# owner's installed MONO is never signalled, addressed or read.

source "$(dirname "$0")/../lib.sh"

BENCH_ID="studio.sedra.mono.bench"
BENCH_DIR="$BUILD_DIR/Bench"
VARIANT="${MONO_BENCH_VARIANT:-release}"
case "$VARIANT" in
  release) BENCH_APP="$BENCH_DIR/MONOBench.app" ;;
  symbols) BENCH_APP="$BENCH_DIR/MONOBenchSymbols.app" ;;
  debug)   BENCH_APP="$BENCH_DIR/MONOBenchDebug.app" ;;
  *) die "MONO_BENCH_VARIANT must be release, symbols or debug" ;;
esac
BENCH_BIN="$BENCH_APP/Contents/MacOS/$APP_NAME"
TOOLS="$BENCH_DIR/tools"
STORE="$BENCH_DIR/clipboard"
ISLAND_LAYER=27
OPEN_MIN_HEIGHT=100
ALL_WIDGETS="battery companion nowPlaying calendar focusTimer system clipboard shelf monitor.cpu monitor.memory monitor.network monitor.storage"

# The process of the running copy, whatever its variant.
bench_pid() {
  local pids
  pids="$(pgrep -f "^$BENCH_DIR/MONOBench[A-Za-z]*\.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true)"
  [[ -n "$pids" ]] || return 1
  [[ "$(printf '%s\n' "$pids" | wc -l | tr -d ' ')" == "1" ]] || die "more than one bench process: $pids"
  printf '%s\n' "$pids"
}

need_pid() { bench_pid || die "the bench copy is not running (scripts/dev/bench.sh launch)"; }

# The bundle of the running copy: commands are addressed to that one.
running_app() {
  local pid="$1" path
  path="$(ps -o command= -p "$pid" 2>/dev/null | sed -n 's|^\(.*\.app\)/Contents/MacOS/.*|\1|p')"
  [[ "$path" == "$BENCH_DIR"/MONOBench*.app ]] || die "pid $pid is not a bench copy"
  printf '%s\n' "$path"
}

tool() {
  # Compiles scripts/dev/<name>.swift once into the bench folder.
  local name="$1"
  mkdir -p "$TOOLS"
  if [[ ! -x "$TOOLS/$name" || "$ROOT/scripts/dev/$name.swift" -nt "$TOOLS/$name" ]]; then
    swiftc -O "$ROOT/scripts/dev/$name.swift" -o "$TOOLS/$name" 2>&1 | grep -v "ld: warning: search path" >&2 || true
  fi
  [[ -x "$TOOLS/$name" ]] || die "could not compile scripts/dev/$name.swift"
  printf '%s\n' "$TOOLS/$name"
}

island_line() {
  "$(tool winlist)" "$1" 2>/dev/null | grep "^layer=$ISLAND_LAYER " || true
}

island_state() {
  local lines height
  lines="$(island_line "$1")"
  if [[ -z "$lines" ]]; then echo hidden; return; fi
  if [[ "$(printf '%s\n' "$lines" | wc -l | tr -d ' ')" != "1" ]]; then echo unknown; return; fi
  height="$(printf '%s\n' "$lines" | sed -n 's/.* h=\([0-9][0-9]*\).*/\1/p')"
  [[ -n "$height" ]] || { echo unknown; return; }
  if (( height >= OPEN_MIN_HEIGHT )); then echo open; else echo rest; fi
}

await_state() {
  local pid="$1" wanted="$2" i
  for i in $(seq 1 30); do
    [[ "$(island_state "$pid")" == "$wanted" ]] && return 0
    sleep 0.2
  done
  return 1
}

command="${1:-}"; shift || true
case "$command" in
  build)
    config="release"; dir="Release"
    [[ "$VARIANT" == "debug" ]] && { config="debug"; dir="Debug"; }
    bench_pid >/dev/null 2>&1 && die "a bench copy is running; stop it before building"
    # Two jobs: other builds may be running on this Mac. build.sh then finds
    # the product up to date and only assembles the bundle.
    ( cd "$ROOT" && swift build -c "$config" --product "$APP_NAME" -j 2 2>&1 | grep -v "ld: warning: search path" | tail -3 )
    MONO_BUNDLE_ID="$BENCH_ID" "$ROOT/scripts/build.sh" "$config"
    built="$BUILD_DIR/$dir/$APP_NAME.app"
    [[ -d "$built" ]] || die "expected $built after the build"
    mkdir -p "$BENCH_DIR"
    rm -rf "$BENCH_APP"
    # Moved, not copied: no app with the bench identifier stays where
    # scripts/install.sh and scripts/package.sh look.
    mv "$built" "$BENCH_APP"
    if [[ "$VARIANT" == "symbols" ]]; then
      # build.sh strips a Release binary; put the unstripped one back.
      cp "$(cd "$ROOT" && swift build -c release --show-bin-path)/$APP_NAME" "$BENCH_BIN"
      codesign --force --sign - --identifier "$BENCH_ID" "$BENCH_APP" 2>/dev/null
      codesign --verify --strict "$BENCH_APP" || die "signature verification failed"
    fi
    log "bench copy: $BENCH_APP ($VARIANT)"
    ;;
  launch)
    [[ -x "$BENCH_BIN" ]] || die "no bench copy at $BENCH_APP (scripts/dev/bench.sh build)"
    id="$(plutil -extract CFBundleIdentifier raw "$BENCH_APP/Contents/Info.plist" 2>/dev/null || true)"
    [[ "$id" == "$BENCH_ID" ]] || die "the copy's identifier is '$id', not $BENCH_ID: refusing to run it"
    bench_pid >/dev/null 2>&1 && die "a bench copy is already running (pid $(bench_pid))"
    mkdir -p "$STORE"
    defaults write "$BENCH_ID" mono.app.hasCompletedOnboarding -bool true
    defaults write "$BENCH_ID" mono.module.island.enabled -bool true
    # What the owner copies while a measurement runs is not for this copy.
    defaults write "$BENCH_ID" mono.module.clipboard.enabled -bool false
    open -n -g ${@+"$@"} -a "$BENCH_APP" --args -mono.automation.trusted YES -mono.nowPlaying.notificationSuffix .bench -mono.clipboard.storageDirectory "$STORE" ${MONO_BENCH_REPORT:+-mono.automation.report "$MONO_BENCH_REPORT"}
    for _ in $(seq 1 100); do bench_pid >/dev/null 2>&1 && break; sleep 0.1; done
    need_pid
    ;;
  pid)
    need_pid
    ;;
  state)
    pid="$(need_pid)"
    echo "$(island_state "$pid") $(island_line "$pid")"
    ;;
  url)
    pid="$(need_pid)"
    [[ "${1:-}" == mono://* ]] || die "usage: bench.sh url mono://…"
    open -g -a "$(running_app "$pid")" "$1"
    ;;
  open|close)
    pid="$(need_pid)"
    wanted="open"; [[ "$command" == "close" ]] && wanted="rest"
    if [[ "$(island_state "$pid")" != "$wanted" ]]; then
      open -g -a "$(running_app "$pid")" "mono://island/toggle"
      await_state "$pid" "$wanted" || die "the Island is '$(island_state "$pid")', not '$wanted'"
    fi
    echo "$(island_state "$pid") $(island_line "$pid")"
    ;;
  cpu)
    pid="$(need_pid)"
    samples="${1:-15}"
    before="$(island_state "$pid")"
    top -l $((samples + 1)) -s 2 -pid "$pid" -stats pid,cpu 2>/dev/null \
      | awk -v pid="$pid" '
          $1 == pid { n += 1; if (n > 1) { sum += $2; if ($2 > max) max = $2; kept += 1; all = all " " $2 } }
          END { if (kept > 0) printf "avg %.2f max %.1f n %d |%s\n", sum / kept, max, kept, all; else print "n/a" }'
    echo "state $before -> $(island_state "$pid")"
    ;;
  mem)
    pid="$(need_pid)"
    echo "rss $(ps -o rss= -p "$pid" | awk '{ printf "%.1f MB", $1 / 1024 }') footprint $(vmmap --summary "$pid" 2>/dev/null | awk '/Physical footprint:/ { print $3; exit }')"
    ;;
  sample)
    pid="$(need_pid)"
    [[ $# -ge 2 ]] || die "usage: bench.sh sample <seconds> <file>"
    sample "$pid" "$1" 1 -file "$2" >/dev/null 2>&1 || die "sample failed"
    echo "$2"
    ;;
  player)
    # Under the name only the bench copy listens to: the owner's MONO does not hear it.
    "$(tool playerinfo)" "${1:-}" .bench ${2:+"$2"} ${3:+"$3"}
    ;;
  widgets)
    # The app stores the *disabled* set, as JSON data; it is read at launch.
    [[ -n "${1:-}" ]] || die "usage: bench.sh widgets <id,id,…|all>   ($ALL_WIDGETS)"
    disabled=""
    if [[ "$1" != "all" ]]; then
      for id in $ALL_WIDGETS; do
        case ",$1," in *",$id,"*) ;; *) disabled="$disabled\"$id\"," ;; esac
      done
    fi
    json="[${disabled%,}]"
    hex="$(printf '%s' "$json" | xxd -p | tr -d '\n')"
    defaults write "$BENCH_ID" mono.island.disabledWidgets -data "$hex"
    echo "disabled at the next launch: $json"
    ;;
  stop)
    pid="$(bench_pid || true)"
    [[ -n "$pid" ]] || { echo "not running"; exit 0; }
    kill -TERM "$pid"
    for _ in $(seq 1 50); do bench_pid >/dev/null 2>&1 || break; sleep 0.1; done
    bench_pid >/dev/null 2>&1 && die "pid $pid did not exit on TERM"
    echo "stopped $pid"
    ;;
  *)
    sed -n '2,17p' "$0"
    exit 2
    ;;
esac
