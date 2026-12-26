#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# A REAL trial: records what the open Island costs while a person uses it.
#
#   scripts/dev/hand.sh          one minute
#   scripts/dev/hand.sh 30       another duration, 5 to 300 seconds
#
# Builds and starts the measurement copy (studio.sedra.mono.bench, with its
# own preferences), never the installed one, and stops it at the end. Quit
# your own MONO first: two Islands would stand on each other. Figures only
# are written: no pointer position, no name of anything (HandTrial.swift).
source "$(dirname "$0")/../lib.sh"
SECONDS_ASKED="${1:-60}"
[[ "$SECONDS_ASKED" =~ ^[0-9]+$ ]] && (( SECONDS_ASKED >= 5 && SECONDS_ASKED <= 300 )) || die "a duration from 5 to 300 seconds"
[[ -z "$(running_copies)" ]] || die "MONO is open: quit it first (its icon in the menu bar, Quit), then run this again"
BENCH="$ROOT/scripts/dev/bench.sh"
REPORT="$BUILD_DIR/Bench/hand-$(date +%Y%m%d-%H%M%S).txt"

"$ROOT/scripts/dev/build-lock.sh" "$BENCH" build
: > "$REPORT"
MONO_BENCH_REPORT="$REPORT" "$BENCH" launch >/dev/null
trap '"$BENCH" stop >/dev/null' EXIT
sleep 6
"$BENCH" url "mono://diagnostics/hand?seconds=$SECONDS_ASKED"
log "Recording for $SECONDS_ASKED s. Use the Island now: move over its controls, turn pages, open and close it."
sleep "$SECONDS_ASKED"
for _ in $(seq 1 20); do [[ -s "$REPORT" ]] && break; sleep 0.5; done
[[ -s "$REPORT" ]] || die "the copy wrote nothing"
{ echo "real trial, $(sw_vers -productVersion), $(sysctl -n hw.model), load average $(sysctl -n vm.loadavg | tr -d '{}'), $(pmset -g batt | head -1)"; cat "$REPORT"; } | tee "$REPORT.tmp"
mv "$REPORT.tmp" "$REPORT"
log "kept in $REPORT"
