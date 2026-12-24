#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Compares the Island's opening latency between builds of MONO, on this Mac.
#
#   scripts/latency.sh name=/abs/MONO.app [name=/abs/MONO.app …]
#
#   SERIES=3 OPENINGS=20 MAX_LOAD=6   (defaults)
#
# Every app must carry the bench bundle identifier: build it with
#   MONO_BUNDLE_ID=studio.sedra.mono.bench scripts/build.sh release
# so that the owner's MONO, its preferences and its history are not touched.
#
# Versions alternate inside a series, and each series starts with another one:
# what drifts on the Mac (heat, load) is shared instead of falling on one of
# them. Per launch, two figures are read from the app's own recorder:
#   first   the first opening after launch;
#   warm    p50 and p95 of all openings. With 20 more openings (n=21) the
#           95th percentile leaves out the single worst, normally the first.
# Time runs from the event that opens the Island to the first layout of its
# open content. The load average is read before each launch, and the run waits
# (one minute at most per launch) for it to fall under MAX_LOAD.

source "$(dirname "$0")/lib.sh"

BENCH_ID="studio.sedra.mono.bench"
SERIES="${SERIES:-3}"
OPENINGS="${OPENINGS:-20}"
MAX_LOAD="${MAX_LOAD:-6}"
[[ $# -gt 0 ]] || die "give at least one name=/absolute/path/MONO.app"

WORK="$(mktemp -d)"
PID=""
APP=""

stop_app() {
  [[ -n "$PID" ]] || return 0
  # Only the process this script started, checked again by its path.
  if [[ "$(ps -o command= -p "$PID" 2>/dev/null || true)" == "$APP/Contents/MacOS/"* ]]; then
    kill "$PID" 2>/dev/null || true
    for _ in $(seq 1 50); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
  fi
  PID=""
}
trap 'stop_app; rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM

swiftc -O "$ROOT/scripts/dev/winlist.swift" -o "$WORK/winlist"

SPECS=("$@")
for spec in "${SPECS[@]}"; do
  path="${spec#*=}"
  [[ "$path" == /* && -d "$path" ]] || die "not an absolute path to an app: $path"
  id="$(defaults read "$path/Contents/Info" CFBundleIdentifier)"
  [[ "$id" == "$BENCH_ID" ]] || die "$path has the identifier $id, not $BENCH_ID"
  [[ -z "$(pgrep -f "^$path/Contents/MacOS/" || true)" ]] || die "$path is already running"
done

defaults write "$BENCH_ID" mono.app.hasCompletedOnboarding -bool true
defaults write "$BENCH_ID" mono.module.island.enabled -bool true
defaults write "$BENCH_ID" mono.module.clipboard.enabled -bool false

load_now() { sysctl -n vm.loadavg | awk '{print $2}' | tr ',' '.'; }

island_is() { # open | rest
  local height
  height="$("$WORK/winlist" "$PID" | sed -n 's/^layer=27 .* h=\([0-9]*\).*/\1/p' | head -1)"
  [[ -n "$height" ]] || return 1
  if [[ "$1" == open ]]; then (( height >= 100 )); else (( height < 100 )); fi
}

# What went wrong is kept with the row: a hidden Island (a full-screen
# application in front, for one) is not a slow one.
toggle_until() {
  open -g -a "$APP" "mono://island/toggle"
  for _ in $(seq 1 40); do island_is "$1" && return 0; sleep 0.05; done
  WHY="wanted $1, saw $("$WORK/winlist" "$PID" | grep '^layer=27 ' | head -1 || true)"
  [[ "$WHY" == *layer=27* ]] || WHY="wanted $1, the Island is hidden"
  return 1
}

read_latency() {
  local line
  open -g -a "$APP" "mono://diagnostics/latency"
  for _ in $(seq 1 8); do
    sleep 0.5
    line="$(/usr/bin/log show --last 10s --style compact --info \
      --predicate "subsystem == \"studio.sedra.mono\" AND processID == $PID AND eventMessage CONTAINS \"island opening latency\"" \
      2>/dev/null | sed -n 's/.*island opening latency: //p' | tail -1)"
    [[ -n "$line" ]] && { echo "$line"; return 0; }
  done
  echo "not found in the log"
}

measure() {
  local name="$1" series="$2" load i missed=0 first warm
  APP="$3"
  WHY=""
  for i in $(seq 1 30); do
    load="$(load_now)"
    awk -v l="$load" -v m="$MAX_LOAD" 'BEGIN { exit !(l < m) }' && break
    sleep 2
  done
  open -n -g -a "$APP" --args -mono.automation.trusted YES \
    -mono.nowPlaying.notificationSuffix .bench -mono.clipboard.storageDirectory "$WORK/clipboard"
  for i in $(seq 1 100); do PID="$(pgrep -f "^$APP/Contents/MacOS/" || true)"; [[ -n "$PID" ]] && break; sleep 0.1; done
  [[ "$PID" =~ ^[0-9]+$ ]] || die "$name did not start (or started twice)"
  sleep 4
  island_is rest || warn "$name: the Island is not at rest before the first opening"
  toggle_until open || missed=$((missed + 1))
  first="$(read_latency)"
  toggle_until rest || missed=$((missed + 1))
  for i in $(seq 1 "$OPENINGS"); do
    sleep 0.3
    toggle_until open || missed=$((missed + 1))
    sleep 0.3
    toggle_until rest || missed=$((missed + 1))
  done
  # The first reading may still be in the ten-second window: twenty cycles
  # put more than that between the two.
  warm="$(read_latency)"
  stop_app
  local verdict="valid"
  if (( missed > 0 )); then verdict="INVALID: $missed unconfirmed, last: $WHY"
  elif ! awk -v l="$load" -v m="$MAX_LOAD" 'BEGIN { exit !(l < m) }'; then verdict="valid, machine loaded"; fi
  echo "| $series | $name | $load | ${first%%,*} | $warm | $verdict |"
}

echo "| Series | Version | Load before | First opening | All openings | Verdict |"
echo "| --- | --- | --- | --- | --- | --- |"
N=${#SPECS[@]}
for s in $(seq 1 "$SERIES"); do
  for k in $(seq 0 $((N - 1))); do
    spec="${SPECS[$(((k + s - 1) % N))]}"
    measure "${spec%%=*}" "$s" "${spec#*=}"
  done
done
