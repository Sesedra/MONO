#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Measures CPU, memory and opening latency of MONO on a SEPARATE copy.
#
#   scripts/perf.sh                       three series, a seeded history of 1 000 items
#   scripts/perf.sh --series 5            five series
#   scripts/perf.sh --counts 100,1000,10000
#   scripts/perf.sh --skip-build          reuse build/Bench/MONOBench.app
#   scripts/perf.sh --no-player           skip the phases that post a synthetic player notification
#   scripts/perf.sh --no-command          skip the Command phase (the palette holds the keyboard while it is open)
#   scripts/perf.sh --no-windows          skip the Windows phase
#   scripts/perf.sh --windows-real        if the copy holds the Accessibility permission, really place the window in front
#   scripts/perf.sh --keep                keep the work folder (seeded histories) afterwards
#
# Run by the Performance agent of iteration 03 with `--series 1` on the real
# app; what that run corrected is in docs/performance.md. For exploring one
# situation by hand, scripts/dev/bench.sh drives the same copy step by step.
#
# What it does
#   1. Builds a Release copy with the bundle identifier studio.sedra.mono.bench
#      (its own preferences domain) and moves it to build/Bench/MONOBench.app.
#      The owner's installed MONO, its preferences and its clipboard history
#      are never touched: see "Isolation" below.
#   2. Seeds clipboard folders with synthetic items (MonoClipboardBench).
#   3. For each series, launches the copy and measures these phases:
#        - at rest with the Island hidden (the app's floor);
#        - Island compact (the resting surface on screen);
#        - Island expanded, static (pinned, nothing playing);
#        - Island with activity: one synthetic player notification makes the
#          track-change activity appear, then the playing mark at rest and
#          the Now Playing tile when expanded; a second one stops it;
#        - 30 open/close cycles (memory drift), then opening latency;
#        - 10 disable/enable cycles of the Island module, then the module off;
#        - Clipboard on with an empty history;
#        - Clipboard on over each seeded history, at rest and expanded;
#        - Command: five openings of the real palette with twelve fixed
#          searches each (mono://diagnostics/command), then at rest;
#        - Windows: thirty layout requests (mono://diagnostics/windows). The
#          copy does not hold the Accessibility permission unless a person
#          granted it, so these are refusals, and the row says so;
#   4. Before and after every phase it reads the copy's window list
#      (scripts/dev/winlist.swift) to confirm what the Island really shows.
#      A phase whose state could not be confirmed is marked, not hidden.
#   5. Collects everything in a Markdown file under
#      build/measurements/.
#
# Figures
#   - CPU from `top` (average and maximum of 2 s samples), and the average
#     again from the kernel's own accounting of the process's CPU time over
#     the same window (scripts/dev/procstat.swift): exact, where top samples.
#   - RSS (resident size) and physical footprint, separately. They are not
#     the same thing: RSS moves with what the system reclaims; the footprint
#     is what the process is charged for.
#
# Isolation
#   - Preferences: domain studio.sedra.mono.bench. The script writes its keys
#     there (onboarding done, Island on, every widget on, Clipboard off) and
#     refuses to run if the identifier is not the bench one.
#   - Clipboard history: MONO's data folder is ~/Library/Application Support/MONO
#     whatever the bundle identifier, so the copy would share the owner's
#     history. Every launch therefore passes -mono.clipboard.storageDirectory
#     pointing inside this script's work folder.
#   - The copy is launched with -mono.automation.trusted YES, which is what
#     lets mono://module/clipboard/on work from a URL.
#   - While Clipboard is on, the copy records what is copied on this Mac
#     during the run, into the work folder. The work folder is deleted at the
#     end (unless --keep). Do not copy anything sensitive while it runs.
#   - Only the process this script started is ever signalled, and only after
#     its executable path has been checked again.
#   - The synthetic player notification carries a name only the bench copy
#     listens to (launched with -mono.nowPlaying.notificationSuffix .bench):
#     the owner's own MONO does not hear it. The first run of this script,
#     before that argument existed, did reach the owner's copy; it no longer
#     can. --no-player skips the phase.
#   - Nothing here posts a key or a pointer event, writes to the pasteboard,
#     or asks for a permission.
#
# Two MONO copies show two menu bar icons and two Islands in the same place
# while this runs. Until the Escape fix of iteration 03 is merged, an open
# Island also takes the Escape key from the app in front: a phase the user
# closed that way is reported as "state not confirmed".
#
# Requires: Xcode Command Line Tools. No sudo, no network.

source "$(dirname "$0")/lib.sh"
set -euo pipefail   # lib.sh sets it too; said here so nobody has to look

# ---------------------------------------------------------------- arguments

SERIES=3
COUNTS="1000"
SKIP_BUILD=0
KEEP=0
PLAYER=1            # post the synthetic player notification
PLAYER_SUFFIX=".bench"  # the name only the bench copy listens to
COMMAND=1           # run the Command phase (the palette takes the keyboard while open)
COMMAND_RUNS=5      # palette openings per series, twelve searches each
WINDOWS=1           # run the Windows phase
WINDOWS_REAL=0      # allow real placements if the copy holds the permission
WINDOWS_COUNT=30    # layout requests per series
SAMPLES=15          # top samples per phase, 2 s apart
SETTLE=12           # seconds after launch before the first measurement
CYCLES=30           # open/close cycles for the memory drift
MODULE_CYCLES=10    # disable/enable cycles of the Island module

while [[ $# -gt 0 ]]; do
  case "$1" in
    --series) SERIES="${2:?--series needs a number}"; shift 2 ;;
    --counts) COUNTS="${2:?--counts needs a list such as 100,1000}"; shift 2 ;;
    --samples) SAMPLES="${2:?--samples needs a number}"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --no-player) PLAYER=0; shift ;;
    --no-command) COMMAND=0; shift ;;
    --no-windows) WINDOWS=0; shift ;;
    --windows-real) WINDOWS_REAL=1; shift ;;
    --keep) KEEP=1; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "unknown argument '$1' (see --help)" ;;
  esac
done
[[ "$SERIES" =~ ^[0-9]+$ && "$SERIES" -ge 1 ]] || die "--series must be a positive number"
[[ "$SAMPLES" =~ ^[0-9]+$ && "$SAMPLES" -ge 2 ]] || die "--samples must be at least 2"
[[ "$COUNTS" =~ ^[0-9]+(,[0-9]+)*$ ]] || die "--counts must look like 100,1000"

# ---------------------------------------------------------------- constants

BENCH_ID="studio.sedra.mono.bench"
OWNER_ID="studio.sedra.mono"
BENCH_DIR="$BUILD_DIR/Bench"
BENCH_APP="$BENCH_DIR/MONOBench.app"
BENCH_BIN="$BENCH_APP/Contents/MacOS/$APP_NAME"
OUT_DIR="$ROOT/build/measurements"
STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT="$OUT_DIR/perf-$STAMP.md"
ISLAND_LAYER=27     # NSWindow.Level.mainMenu (24) + 3, see IslandPanel.swift
OPEN_MIN_HEIGHT=100 # an open Island's window is taller than this; at rest it is under 60

[[ "$BENCH_ID" != "$OWNER_ID" ]] || die "the bench identifier must differ from the owner's"

for tool in top ps swiftc swift open log plutil defaults awk sed pgrep sw_vers sysctl xxd; do
  command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done

WORK=""
PID=""
ROWS=""      # table rows, one per line
NOTES=""     # free text appended under the table
LATENCY=""   # one line per series
COMMAND_LINES="" # one line per palette run
WINDOWS_LINES="" # one line per series
SAMPLE_LINES="" # every CPU sample of every phase
PLAYING=0    # 1 between the "playing" and the "stopped" notification

note() { NOTES="${NOTES}- $*"$'\n'; }

# ------------------------------------------------------------------ process

# True when $1 is a live process whose executable is the bench binary.
is_ours() {
  local pid="$1" command
  [[ -n "$pid" ]] || return 1
  command="$(ps -o command= -p "$pid" 2>/dev/null || true)"
  [[ "$command" == "$BENCH_BIN"* ]]
}

bench_pids() {
  # Processes whose command line starts with the bench binary's path.
  pgrep -f "^$BENCH_BIN" 2>/dev/null || true
}

stop_bench() {
  [[ -n "$PID" ]] || return 0
  if is_ours "$PID"; then
    kill "$PID" 2>/dev/null || true
    local i
    for i in $(seq 1 50); do is_ours "$PID" || break; sleep 0.1; done
    if is_ours "$PID"; then
      warn "the bench copy (pid $PID) did not exit on TERM; sending KILL"
      kill -KILL "$PID" 2>/dev/null || true
    fi
  fi
  PID=""
}

cleanup() {
  local status=$?
  # Never leave a synthetic track "playing" on this Mac's listeners.
  if [[ "$PLAYING" == "1" && -n "$WORK" && -x "$WORK/playerinfo" ]]; then
    "$WORK/playerinfo" stopped "$PLAYER_SUFFIX" >/dev/null 2>&1 || true
    PLAYING=0
  fi
  stop_bench
  if [[ -n "$WORK" && -d "$WORK" && "$KEEP" == "0" ]]; then
    # Holds synthetic items and whatever was copied during the run.
    rm -rf "$WORK"
  elif [[ -n "$WORK" && -d "$WORK" ]]; then
    warn "work folder kept: $WORK (it may hold what was copied during the run)"
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Launches the bench copy with a clipboard folder and waits for its pid.
#   launch_bench <clipboard folder>
launch_bench() {
  local folder="$1" before after candidate i
  [[ "$folder" == /* ]] || die "the clipboard folder must be an absolute path"
  mkdir -p "$folder"
  before="$(bench_pids)"
  [[ -z "$before" ]] || die "a bench copy is already running (pid $before); it was not started by this run, so it is left alone. Quit it and start again."

  # -n: a new instance; -g: do not bring it to the front.
  open -n -g -a "$BENCH_APP" --args \
    -mono.automation.trusted YES \
    -mono.nowPlaying.notificationSuffix "$PLAYER_SUFFIX" \
    -mono.clipboard.storageDirectory "$folder"

  PID=""
  for i in $(seq 1 100); do
    after="$(bench_pids)"
    if [[ -n "$after" ]]; then
      # Exactly one, and its executable is ours.
      if [[ "$(printf '%s\n' "$after" | wc -l | tr -d ' ')" == "1" ]]; then
        candidate="$after"
        if is_ours "$candidate"; then PID="$candidate"; break; fi
      else
        die "more than one bench process appeared: $after"
      fi
    fi
    sleep 0.1
  done
  [[ -n "$PID" ]] || die "the bench copy did not start within 10 s"
  log "bench copy running, pid $PID"
}

# Sends a mono:// command to the bench copy, and to nothing else.
drive() {
  is_ours "$PID" || die "the bench copy (pid $PID) is gone"
  # `open -a <path> <url>` delivers to the instance already running from
  # that path (seen on the real app, iterations 02 and 03). The check after
  # it stops the run if a second instance ever appears.
  open -g -a "$BENCH_APP" "$1"
  local count
  count="$(bench_pids | wc -l | tr -d ' ')"
  [[ "$count" == "1" ]] || die "after '$1' there are $count bench processes; expected 1"
}

# ------------------------------------------------------------- Island state

# Prints: open | rest | hidden | unknown
island_state() {
  local lines height
  lines="$("$WORK/winlist" "$PID" 2>/dev/null | grep "^layer=$ISLAND_LAYER " || true)"
  if [[ -z "$lines" ]]; then echo hidden; return; fi
  if [[ "$(printf '%s\n' "$lines" | wc -l | tr -d ' ')" != "1" ]]; then echo unknown; return; fi
  height="$(printf '%s\n' "$lines" | sed -n 's/.* h=\([0-9][0-9]*\).*/\1/p')"
  [[ -n "$height" ]] || { echo unknown; return; }
  if (( height >= OPEN_MIN_HEIGHT )); then echo open; else echo rest; fi
}

island_geometry() {
  "$WORK/winlist" "$PID" 2>/dev/null | grep "^layer=$ISLAND_LAYER " | head -1 || true
}

# Waits up to 6 s for the Island to be in state $1. Returns 0 or 1.
await_island() {
  local wanted="$1" i
  for i in $(seq 1 30); do
    [[ "$(island_state)" == "$wanted" ]] && return 0
    sleep 0.2
  done
  return 1
}

# ----------------------------------------------------------------- sampling

# "<cpu ns> <footprint bytes> <resident bytes>" from the kernel, or nothing.
procstat() {
  "$WORK/procstat" "$PID" 2>/dev/null || true
}

megabytes() {
  awk -v bytes="${1:-}" 'BEGIN { if (bytes == "") print "n/a"; else printf "%.1f", bytes / 1048576 }'
}

rss_mb() {
  local stat
  stat="$(procstat)"
  megabytes "$(printf '%s' "$stat" | awk '{ print $3 }')"
}

footprint_mb() {
  local stat
  stat="$(procstat)"
  megabytes "$(printf '%s' "$stat" | awk '{ print $2 }')"
}

threads() {
  { ps -M -p "$PID" 2>/dev/null || true; } | awk 'NR > 1' | wc -l | tr -d ' '
}

now_ns() {
  # Wall clock in nanoseconds (macOS `date` has no %N).
  perl -MTime::HiRes=time -e 'printf "%.0f\n", time * 1e9'
}

# Average CPU, in percent of one core, between two procstat readings.
#   cpu_between <cpu ns before> <wall ns before> <cpu ns after> <wall ns after>
cpu_between() {
  awk -v c0="${1:-}" -v w0="${2:-}" -v c1="${3:-}" -v w1="${4:-}" 'BEGIN {
    if (c0 == "" || c1 == "" || w1 <= w0) print "n/a"; else printf "%.2f", 100 * (c1 - c0) / (w1 - w0)
  }'
}

# Prints "average max" of the CPU column over $SAMPLES samples, 2 s apart.
# The first sample of top has no interval behind it and is discarded.
# Every sample kept is also written to $WORK/last-samples, for the report:
# an average says nothing about whether it is steady or one burst.
cpu_stats() {
  { top -l $((SAMPLES + 1)) -s 2 -pid "$PID" -stats pid,cpu 2>/dev/null || true; } \
    | awk -v pid="$PID" -v list="$WORK/last-samples" '
        $1 == pid { n += 1; if (n > 1) { sum += $2; if ($2 > max) max = $2; kept += 1; all = all " " $2 } }
        END {
          print all > list
          if (kept > 0) printf "%.2f %.1f", sum / kept, max; else printf "n/a n/a"
        }'
}

# Appends one row to the table.
#   add_row <series> <label> <state> <cpu avg> <cpu max> <cpu exact> <note>
add_row() {
  ROWS="${ROWS}| $1 | $2 | $3 | $4 | $5 | $6 | $(rss_mb) | $(footprint_mb) | $(threads) | ${7:-} |"$'\n'
}

# measure <series> <phase label> <expected island state> [note]
# Confirms the state before and after, samples in between, appends a row.
measure() {
  local series="$1" label="$2" expected="$3" extra="${4:-}"
  local before after ok cpu avg max exact c0 w0 c1 w1
  is_ours "$PID" || die "the bench copy died before '$label'"
  before="$(island_state)"
  c0="$(procstat | awk '{ print $1 }')"; w0="$(now_ns)"
  cpu="$(cpu_stats)"
  c1="$(procstat | awk '{ print $1 }')"; w1="$(now_ns)"
  avg="${cpu%% *}"; max="${cpu##* }"
  exact="$(cpu_between "$c0" "$w0" "$c1" "$w1")"
  after="$(island_state)"
  if [[ "$before" == "$expected" && "$after" == "$expected" ]]; then
    ok="yes"
  else
    ok="NO (wanted $expected, saw $before then $after)"
    warn "series $series, $label: Island state not confirmed ($before → $after, wanted $expected)"
  fi
  add_row "$series" "$label" "$ok" "$avg" "$max" "$exact" "$extra"
  SAMPLE_LINES="${SAMPLE_LINES}| $series | $label |$(cat "$WORK/last-samples" 2>/dev/null || true) |"$'\n'
  log "series $series · $label · cpu avg $avg % max $max % (cpu time $exact %) · rss $(rss_mb) MB · footprint $(footprint_mb) MB · state $ok"
}

# A phase that is not measured: said in the table, with the reason.
skipped() {
  ROWS="${ROWS}| $1 | $2 | not measured | | | | | | | $3 |"$'\n'
  log "series $1 · $2 · not measured: $3"
}

# ------------------------------------------------------------------- phases

toggle_and_wait() {
  local wanted="$1"
  drive "mono://island/toggle"
  await_island "$wanted" || warn "the Island did not reach '$wanted' after a toggle (it is '$(island_state)')"
}

# Brings the Island to `open` or `rest` whatever it shows now.
ensure_island() {
  local wanted="$1" state
  state="$(island_state)"
  [[ "$state" == "$wanted" ]] && return 0
  if [[ "$state" == "hidden" ]]; then
    drive "mono://island/show"
    await_island rest || true
    [[ "$wanted" == "rest" ]] && return 0
  fi
  toggle_and_wait "$wanted"
}

# One synthetic player notification (see "Isolation").
player() {
  "$WORK/playerinfo" "$1" "$PLAYER_SUFFIX" >/dev/null 2>&1 || warn "could not post the '$1' player notification"
  if [[ "$1" == "stopped" ]]; then PLAYING=0; else PLAYING=1; fi
}

collect_latency() {
  local series="$1" line
  drive "mono://diagnostics/latency"
  sleep 2
  # The subsystem is a constant of the code, whatever the bundle identifier.
  line="$(/usr/bin/log show --last 2m --style compact --info \
            --predicate "subsystem == \"$OWNER_ID\" AND processID == $PID AND eventMessage CONTAINS \"island opening latency\"" \
            2>/dev/null | grep "island opening latency" | tail -1 | sed 's/.*island opening latency: //' || true)"
  LATENCY="${LATENCY}| $series | ${line:-not found in the log} |"$'\n'
}

# The Island with activity. One notification says a track started: at rest
# the Island shows the activity for a few seconds, then keeps the playing
# mark; expanded, it shows the Now Playing tile with the moving indicator.
phase_activity() {
  local series="$1" c0 w0 c1 w1 before after
  if [[ "$PLAYER" == "0" ]]; then
    skipped "$series" "Island with activity (synthetic player)" "--no-player"
    return
  fi
  ensure_island rest
  sleep 2
  # The activity itself lasts under three seconds: too short for top.
  # Its cost is read from the process's CPU time over a fixed window that
  # holds the arrival, the stay and the return to rest.
  before="$(island_geometry)"
  c0="$(procstat | awk '{ print $1 }')"; w0="$(now_ns)"
  player playing
  sleep 1
  after="$(island_geometry)"
  sleep 5
  c1="$(procstat | awk '{ print $1 }')"; w1="$(now_ns)"
  if [[ "$before" != "$after" ]]; then
    add_row "$series" "activity: a track starts (6 s window: arrival, stay, return)" "yes (window $after during it)" "" "" "$(cpu_between "$c0" "$w0" "$c1" "$w1")" "cpu time only"
  else
    add_row "$series" "activity: a track starts (6 s window)" "NO (the window did not change: no activity was shown)" "" "" "$(cpu_between "$c0" "$w0" "$c1" "$w1")" "cpu time only"
    warn "series $series: the Island's window did not change after the player notification"
  fi

  await_island rest || true
  measure "$series" "Island compact, a track playing (synthetic)" rest
  toggle_and_wait open
  sleep 4
  note "series $series: Island window open with a track: $(island_geometry)"
  measure "$series" "Island expanded, a track playing (synthetic)" open
  player stopped
  sleep 2
  toggle_and_wait rest
  sleep 2
}

# Open/close cycles: memory drift, then the latency of those openings.
phase_cycles() {
  local series="$1" before_rss before_foot i
  ensure_island rest
  before_rss="$(rss_mb)"; before_foot="$(footprint_mb)"
  for i in $(seq 1 "$CYCLES"); do
    drive "mono://island/toggle"; sleep 0.9
    drive "mono://island/toggle"; sleep 0.9
  done
  await_island rest || warn "after $CYCLES cycles the Island is '$(island_state)', not at rest"
  sleep 3
  measure "$series" "Island compact after $CYCLES open/close cycles" rest \
    "RSS $before_rss → $(rss_mb) MB · footprint $before_foot → $(footprint_mb) MB"
  collect_latency "$series"
}

# Disable/enable cycles of the Island module: nothing may be left behind,
# in memory or in work, by a module that was switched off.
phase_module_cycles() {
  local series="$1" before_rss before_foot i failed=0
  ensure_island rest
  before_rss="$(rss_mb)"; before_foot="$(footprint_mb)"
  for i in $(seq 1 "$MODULE_CYCLES"); do
    drive "mono://module/island/off"
    await_island hidden || failed=$((failed + 1))
    drive "mono://module/island/on"
    await_island rest || failed=$((failed + 1))
  done
  [[ "$failed" == "0" ]] || note "series $series: $failed of $((MODULE_CYCLES * 2)) module switches did not reach the expected state"
  sleep 3
  measure "$series" "Island compact after $MODULE_CYCLES disable/enable cycles" rest \
    "RSS $before_rss → $(rss_mb) MB · footprint $before_foot → $(footprint_mb) MB"
  drive "mono://module/island/off"
  await_island hidden || true
  sleep 2
  measure "$series" "Island module off" hidden
  drive "mono://module/island/on"
  await_island rest || warn "the Island did not come back after being switched on"
}

# ---- The modules of iteration 03 ------------------------------------------

# The last "<marker>" line the copy wrote to the system log, without the prefix.
log_line() {
  /usr/bin/log show --last 3m --style compact --info \
      --predicate "subsystem == \"$OWNER_ID\" AND processID == $PID AND eventMessage CONTAINS \"$1\"" \
      2>/dev/null | grep "$1" | tail -1 | sed "s/.*$1/$1/" || true
}

# How many "<marker>" lines the copy wrote to the system log so far.
log_count() {
  /usr/bin/log show --last 10m --style compact --info \
      --predicate "subsystem == \"$OWNER_ID\" AND processID == $PID AND eventMessage CONTAINS \"$1\"" \
      2>/dev/null | grep -c "$1" || true
}

# "Command open with successive searches". mono://diagnostics/command opens
# the real palette, sets twelve fixed queries one after the other as typing
# would (applications, commands, two calculations; no Return, nothing is
# activated) and closes it. While the palette is open (a second or two per
# run) it holds the keyboard, as it does for a person: this is the one phase
# that can take keystrokes from whoever is using the Mac. --no-command skips it.
phase_command() {
  local series="$1" c0 w0 c1 w1 before_rss before_foot i line seen wait
  if [[ "$COMMAND" == "0" ]]; then
    skipped "$series" "Command open with successive searches" "--no-command"
    return
  fi
  ensure_island rest
  sleep 2
  before_rss="$(rss_mb)"; before_foot="$(footprint_mb)"
  c0="$(procstat | awk '{ print $1 }')"; w0="$(now_ns)"
  for i in $(seq 1 "$COMMAND_RUNS"); do
    # One run at a time: a second request while a run is in progress closes
    # the palette of the first, which then reports "queries 4 of 12" (seen in
    # the first campaign, which slept four seconds here). Wait for this
    # run's own line before the next.
    seen="$(log_count "command diagnostics")"
    drive "mono://diagnostics/command"
    line=""
    for wait in $(seq 1 40); do
      sleep 0.5
      if [[ "$(log_count "command diagnostics")" -gt "$seen" ]]; then line="$(log_line "command diagnostics")"; break; fi
    done
    COMMAND_LINES="${COMMAND_LINES}| $series | $i | ${line:-no line within 20 s} |"$'\n'
    sleep 1
  done
  c1="$(procstat | awk '{ print $1 }')"; w1="$(now_ns)"
  add_row "$series" "Command: $COMMAND_RUNS palette openings, 12 searches each ($(awk -v a="$w0" -v b="$w1" 'BEGIN { printf "%.0f", (b - a) / 1e9 }') s window)" "n/a" "" "" \
    "$(cpu_between "$c0" "$w0" "$c1" "$w1")" \
    "cpu time only · RSS $before_rss → $(rss_mb) MB · footprint $before_foot → $(footprint_mb) MB"
  sleep 3
  measure "$series" "Island compact after the Command searches (palette closed)" rest \
    "footprint $before_foot → $(footprint_mb) MB"
}

# "Repeated Windows layouts". Placing a window needs the Accessibility
# permission, which this script never asks for. It first asks the copy what
# it holds (count=0 places nothing):
#   - not granted (the normal case): the requests are measured as what they
#     are, refusals that reach no application, and the row says so;
#   - granted: placements would move the focused window of whatever
#     application is in front. They run only with --windows-real, which a
#     person passes after putting a window they do not mind moving in front.
phase_windows() {
  local series="$1" c0 w0 c1 w1 before_foot state line kind
  if [[ "$WINDOWS" == "0" ]]; then
    skipped "$series" "repeated Windows layouts" "--no-windows"
    return
  fi
  ensure_island rest
  drive "mono://module/windows/on"
  sleep 3
  drive "mono://diagnostics/windows?count=0"
  sleep 2
  state="$(log_line "windows diagnostics")"
  case "$state" in
    *"Accessibility NOT granted"*) kind="refusals (Accessibility not granted to the bench copy: no window was touched)" ;;
    *"Accessibility granted"*)
      if [[ "$WINDOWS_REAL" != "1" ]]; then
        skipped "$series" "repeated Windows layouts" "the bench copy holds the Accessibility permission: real placements move the window in front, pass --windows-real to allow it"
        drive "mono://module/windows/off"; sleep 1
        return
      fi
      kind="REAL placements of the window in front" ;;
    *)
      skipped "$series" "repeated Windows layouts" "the copy did not answer the permission question (${state:-no log line})"
      drive "mono://module/windows/off"; sleep 1
      return ;;
  esac
  before_foot="$(footprint_mb)"
  c0="$(procstat | awk '{ print $1 }')"; w0="$(now_ns)"
  drive "mono://diagnostics/windows?count=$WINDOWS_COUNT"
  sleep 6
  c1="$(procstat | awk '{ print $1 }')"; w1="$(now_ns)"
  line="$(log_line "windows diagnostics")"
  WINDOWS_LINES="${WINDOWS_LINES}| $series | ${line:-not found in the log} |"$'\n'
  add_row "$series" "Windows: $WINDOWS_COUNT layout requests, $kind (6 s window)" "n/a" "" "" \
    "$(cpu_between "$c0" "$w0" "$c1" "$w1")" "cpu time only · footprint $before_foot → $(footprint_mb) MB"
  sleep 2
  measure "$series" "Island compact, Windows on and idle" rest
  drive "mono://module/windows/off"
  sleep 2
  measure "$series" "Island compact, Windows switched off again" rest
}

run_series() {
  local series="$1" empty="$WORK/clipboard-empty-$1" count folder

  # ---- Launch 1: Clipboard off.
  defaults write "$BENCH_ID" mono.module.clipboard.enabled -bool false
  launch_bench "$empty"
  sleep "$SETTLE"
  await_island rest || note "series $series: the Island was not at rest $SETTLE s after launch (state: $(island_state), window: $(island_geometry))"
  note "series $series: Island window at rest: $(island_geometry)"

  drive "mono://island/hide"
  await_island hidden || warn "the Island did not hide"
  sleep 2
  measure "$series" "at rest, Island hidden" hidden
  drive "mono://island/show"
  await_island rest || warn "the Island did not come back"
  sleep 2

  measure "$series" "Island compact" rest

  toggle_and_wait open
  sleep 4
  note "series $series: Island window open: $(island_geometry)"
  measure "$series" "Island expanded, static (pinned)" open
  toggle_and_wait rest
  sleep 2

  phase_activity "$series"
  phase_cycles "$series"
  phase_module_cycles "$series"
  phase_command "$series"
  phase_windows "$series"

  drive "mono://module/clipboard/on"
  sleep 4
  measure "$series" "Island compact, Clipboard on, empty history" rest
  drive "mono://module/clipboard/off"
  sleep 1
  stop_bench

  # ---- One launch per seeded history: the folder is a launch argument.
  local old_ifs="$IFS"
  IFS=','
  for count in $COUNTS; do
    IFS="$old_ifs"
    folder="$WORK/seed-$series/items-$count"
    # A fresh copy per series: the app writes to it (prune, captures).
    mkdir -p "$WORK/seed-$series"
    cp -R "$WORK/seed/items-$count" "$folder"
    defaults write "$BENCH_ID" mono.module.clipboard.enabled -bool true
    launch_bench "$folder"
    sleep "$SETTLE"
    measure "$series" "Island compact, Clipboard on, $count items" rest
    toggle_and_wait open
    sleep 4
    measure "$series" "Island expanded, Clipboard on, $count items" open
    toggle_and_wait rest
    stop_bench
    IFS=','
  done
  IFS="$old_ifs"
  defaults write "$BENCH_ID" mono.module.clipboard.enabled -bool false
}

# ---------------------------------------------------------------- build etc.

if [[ "$SKIP_BUILD" == "0" ]]; then
  log "Building the measurement copy ($BENCH_ID)"
  # scripts/build.sh refuses to assemble the bundle while a French key is
  # defined twice (QA-B1): fix that first.
  MONO_BUNDLE_ID="$BENCH_ID" "$ROOT/scripts/build.sh" release
  built="$BUILD_DIR/Release/$APP_NAME.app"
  [[ -d "$built" ]] || die "expected $built after the build"
  mkdir -p "$BENCH_DIR"
  rm -rf "$BENCH_APP"
  # Moved, not copied: no app with the bench identifier is left where
  # scripts/install.sh and scripts/package.sh look.
  mv "$built" "$BENCH_APP"
fi
[[ -x "$BENCH_BIN" ]] || die "no measurement copy at $BENCH_APP (run without --skip-build)"
actual_id="$(plutil -extract CFBundleIdentifier raw "$BENCH_APP/Contents/Info.plist" 2>/dev/null || true)"
[[ "$actual_id" == "$BENCH_ID" ]] || die "the copy's identifier is '$actual_id', not $BENCH_ID: refusing to run it"
[[ -z "$(bench_pids)" ]] || die "a bench copy is already running; quit it first"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-perf.XXXXXX")"
log "Work folder: $WORK"

log "Compiling the helpers (window list, process statistics, player notification)"
for helper in winlist procstat playerinfo; do
  swiftc -O "$ROOT/scripts/dev/$helper.swift" -o "$WORK/$helper" 2>&1 | grep -v "ld: warning: search path" || true
  [[ -x "$WORK/$helper" ]] || die "could not compile scripts/dev/$helper.swift"
done

log "Seeding clipboard histories ($COUNTS items)"
( cd "$ROOT" && swift run -c release -j 2 MonoClipboardBench "$WORK/seed" --counts "$COUNTS" 2>&1 \
    | grep -v "ld: warning: search path" > "$WORK/seed.log" ) || die "MonoClipboardBench failed (see $WORK/seed.log)"
old_ifs="$IFS"; IFS=','
for count in $COUNTS; do
  [[ -f "$WORK/seed/items-$count/clipboard.sqlite" ]] || die "no seeded history for $count items"
done
IFS="$old_ifs"

# The copy's own preferences: no onboarding window in the measurements,
# Island on with every widget (an earlier exploration with scripts/dev/bench.sh
# may have disabled some), Clipboard off until a phase turns it on.
defaults write "$BENCH_ID" mono.app.hasCompletedOnboarding -bool true
defaults write "$BENCH_ID" mono.module.island.enabled -bool true
defaults write "$BENCH_ID" mono.module.clipboard.enabled -bool false
defaults write "$BENCH_ID" mono.island.disabledWidgets -data "$(printf '[]' | xxd -p)"

log "Measuring: $SERIES series. Keep the pointer away from the top of the screen, and do not copy anything sensitive."
for series in $(seq 1 "$SERIES"); do
  run_series "$series"
done

# ------------------------------------------------------------------- report

mkdir -p "$OUT_DIR"
{
  echo "# Measurements, $STAMP"
  echo
  echo "Produced by \`scripts/perf.sh\` on the measurement copy (\`$BENCH_ID\`). The owner's installed MONO was not involved."
  echo
  echo "| | |"
  echo "| --- | --- |"
  echo "| Commit | \`$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)\` |"
  echo "| Version | $VERSION ($(build_number)) |"
  echo "| Model | $(sysctl -n hw.model 2>/dev/null || echo unknown) |"
  echo "| Memory | $(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 )) GB |"
  echo "| macOS | $(sw_vers -productVersion) ($(sw_vers -buildVersion)) |"
  echo "| Power | $(pmset -g batt 2>/dev/null | head -1 | sed "s/Now drawing from //; s/'//g" || echo unknown) |"
  echo "| Load average at the end | $(sysctl -n vm.loadavg 2>/dev/null || echo unknown) |"
  echo "| Series | $SERIES, $SAMPLES samples of 2 s per phase, $SETTLE s settle after launch |"
  echo
  echo "## Phases"
  echo
  echo "CPU avg and max are the share of one core reported by \`top\` over $SAMPLES samples of 2 s (first sample discarded). \"CPU time\" is the average over the same window from the kernel's accounting of the process's CPU time: exact, where top samples. RSS (resident size) and physical footprint come from the same accounting and are different things: RSS moves with what the system reclaims, the footprint is what the process is charged for. \"State confirmed\" compares the Island's window (layer $ISLAND_LAYER in the window list) before and after the phase with what the phase expects; a row that says NO was measured in an unknown state and must not be quoted."
  echo
  echo "| Series | Phase | State confirmed | CPU avg % (top) | CPU max % (top) | CPU % (CPU time) | RSS MB | Footprint MB | Threads | Notes |"
  echo "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"
  printf '%s' "$ROWS"
  echo
  echo "## CPU samples"
  echo
  echo "Every 2 s sample behind the averages above, in order. One high sample in a quiet phase is a burst (the minute changing on the clock, someone's pointer over the Island); a phase that is high throughout is a cost."
  echo
  echo "| Series | Phase | Samples (% of one core) |"
  echo "| --- | --- | --- |"
  printf '%s' "$SAMPLE_LINES"
  echo
  echo "## Opening latency"
  echo
  echo "From \`mono://diagnostics/latency\`, read back from the system log after the $CYCLES cycles of each series: time from the event that opens the Island to the first layout of its open content. It is a wall-clock time: on a busy machine (see the load average) it measures the machine, not MONO."
  echo
  echo "| Series | Reported |"
  echo "| --- | --- |"
  printf '%s' "$LATENCY"
  echo
  echo "## Command"
  echo
  echo "From \`mono://diagnostics/command\`: the real palette is opened, twelve fixed queries are set one after the other (\`s sa saf safa safari is isl island set settings 12*4 200+10%\`), nothing is activated, the palette is closed. \"opening\" is the time to show the palette; \"search ms\" the synchronous ranking of each query; \"rows\" the results shown once the query settled (file answers included, from three characters). Wall-clock times."
  echo
  echo "| Series | Run | Reported |"
  echo "| --- | --- | --- |"
  printf '%s' "$COMMAND_LINES"
  echo
  echo "## Windows"
  echo
  echo "From \`mono://diagnostics/windows\`. Without the Accessibility permission every request is refused before anything is sent to an application: the line then measures the cost of a refusal, not of a placement."
  echo
  echo "| Series | Reported |"
  echo "| --- | --- |"
  printf '%s' "$WINDOWS_LINES"
  echo
  echo "## Notes"
  echo
  printf '%s' "$NOTES"
  echo "- Seeding output of MonoClipboardBench:"
  echo
  echo '```'
  # Without the build's progress lines, and without the path of the work folder.
  { cat "$WORK/seed.log" 2>/dev/null || true; } \
    | { grep -v -e '^\[' -e '^Building for' -e '^Build complete' || true; } \
    | sed "s|$WORK|<work folder>|g"
  echo '```'
  echo
  echo "## Limits"
  echo
  echo "- One machine, whatever else was running (see the load average above). No Instruments: no frame rate, no leak check, no GPU figure."
  echo "- The process's own CPU only. Animations that run in the system's render server (the playing indicator, the meters) are not charged to MONO and are not in these figures."
  echo "- Windows placements were measured only as far as the permission held by the copy allows (see the Windows section): without it, no real window was moved and no placement time exists."
  echo "- The synthetic player notification gives the tile a track without a position: the progress bar and the two-second position reading of a real player with controls allowed are not exercised."
  echo "- The pointer must stay away from the Island for the 'at rest' phases; the script cannot check that."
  echo "- Opening by URL pins the Island; hover and click openings are not measured here."
  echo "- With Clipboard on, anything copied during the run was captured into the work folder, which was then deleted."
} > "$REPORT"

log "Report written to $REPORT"
