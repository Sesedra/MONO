#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Hours of use of the measurement copy, without a hand, and what they leave.
#
#   scripts/dev/bench.sh build && scripts/dev/endurance.sh <hours> [folder]
#
# Each round opens the Island, follows lyrics, tosses the coin, turns every
# page, opens every detail, closes; each tenth one also goes through what a
# sleep, a wake and a change of displays do (simulated) and restarts modules.
# After each round, at rest: memory, threads, open files, processor, wake-ups.
#
# MONO_ENDURANCE_ROUNDS stops it earlier, once that many rounds are played.
#
# It gives way to the person: rounds are played only when nobody has touched
# the Mac for two minutes, and the copy hides its Island as soon as somebody
# does. It keeps the display on meanwhile (`caffeinate`), for its own duration
# and no longer. Events come from the script: this is not a trial by hand.
source "$(dirname "$0")/../lib.sh"
BENCH="$ROOT/scripts/dev/bench.sh" ID="studio.sedra.mono.bench"
HOURS="${1:?usage: endurance.sh <hours> [folder]}"
OUT="${2:-$BUILD_DIR/Bench/endurance-$(date +%Y%m%d-%H%M)}"
IDLE_NEEDED="${MONO_ENDURANCE_IDLE:-120}"
[[ -z "$("$BENCH" pid 2>/dev/null || true)" ]] || die "a bench copy is already running"
mkdir -p "$OUT"; REPORT="$OUT/lines.txt"; : > "$REPORT"
caffeinate -di -w $$ &

idle() { ioreg -c IOHIDSystem -d 4 2>/dev/null | awk '/HIDIdleTime/ { print int($NF / 1000000000); exit }'; }
lyrics="$HOME/Library/Application Support/$ID/Lyrics"; mkdir -p "$lyrics"
song="$(printf 'mono measurement\nsynthetic track' | shasum -a 256 | cut -d' ' -f1)"
for s in $(seq 0 239); do printf '[%02d:%02d.00]Hold the light a little longer %d\n' $((s / 60)) $((s % 60)) "$s"; done > "$lyrics/$song.lrc"
for module in island monitor shelf creative windows command; do defaults write "$ID" "mono.module.$module.enabled" -bool true; done

MONO_BENCH_REPORT="$REPORT" "$BENCH" launch >/dev/null
trap '"$BENCH" stop >/dev/null 2>&1 || true; rm -rf "$lyrics"' EXIT
PID="$("$BENCH" pid)"; PROCSTAT="$BUILD_DIR/Bench/tools/procstat"
"$BENCH" state >/dev/null; swiftc -O "$ROOT/scripts/dev/procstat.swift" -o "$PROCSTAT" 2>/dev/null
sleep 8
echo "time,round,kind,cpu_ns,footprint,rss,threads,files,wakeups" > "$OUT/samples.csv"
sample() { echo "$(date +%s),$1,$2,$("$PROCSTAT" "$PID" | tr ' ' ',')" >> "$OUT/samples.csv"; }
# `leaks` stops the copy for an instant and reads it; nothing is written there.
leaks_now() { leaks "$PID" 2>/dev/null | grep -E "leaks? for" | tail -1 | sed "s/^/$1: /" >> "$OUT/leaks.txt" || true; }
alive() { kill -0 "$PID" 2>/dev/null || { echo "THE COPY IS GONE after round $round" | tee -a "$OUT/verdict.txt"; exit 1; }; }

END=$(( $(date +%s) + $(awk "BEGIN { print int($HOURS * 3600) }") )); round=0 hidden=0 lost=0
sample 0 start
while (( $(date +%s) < END && round < ${MONO_ENDURANCE_ROUNDS:-1000000} )); do
  alive
  if (( $(idle) < IDLE_NEEDED )); then
    if (( hidden == 0 )); then "$BENCH" url "mono://island/hide"; hidden=1; fi
    sleep 20; sample "$round" away; sleep 10; continue
  fi
  if (( hidden == 1 )); then "$BENCH" url "mono://island/show"; hidden=0; sleep 2; fi
  round=$((round + 1)); kind=plain; query=""
  if (( round % 10 == 0 )); then
    kind=sleep; query="?sleep=1"
    for module in monitor shelf creative windows; do "$BENCH" url "mono://module/$module/off"; done; sleep 1
    for module in monitor shelf creative windows; do "$BENCH" url "mono://module/$module/on"; done; sleep 1
  fi
  # Music's format one round, Spotify's the next: another player each time.
  if (( round % 2 )); then "$BENCH" player playing spotify $((round * 7 % 200)); else "$BENCH" player playing; fi
  before="$(grep -c "^exercise" "$REPORT" || true)"
  "$BENCH" url "mono://diagnostics/exercise$query"
  for _ in $(seq 1 90); do [[ "$(grep -c "^exercise" "$REPORT" || true)" != "$before" ]] && break; sleep 0.5; alive; done
  [[ "$(grep -c "^exercise" "$REPORT" || true)" != "$before" ]] || { lost=$((lost + 1)); echo "round $round gave no answer" >> "$OUT/verdict.txt"; }
  "$BENCH" player stopped; "$BENCH" player stopped spotify
  sleep 4; sample "$round" "$kind"
  if (( round == 20 )); then leaks_now "round 20"; fi
done
leaks_now "round $round"
echo "rounds $round, without an answer $lost" | tee -a "$OUT/verdict.txt"
python3 "$ROOT/scripts/dev/endurance-table.py" "$OUT" | tee "$OUT/table.md"
