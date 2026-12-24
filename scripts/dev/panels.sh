#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Opens each panel of the measurement copy for half a second and prints the
# size of its window, as the window server sees it. A panel that opens at one
# point, off screen or not at all is caught here and by no unit test: that is
# how the Windows picker of 0.3.0 was broken without anybody knowing.
#
#   scripts/dev/bench.sh build && scripts/dev/panels.sh
#
# Each panel takes the keyboard while it is open: do not type meanwhile.
# Clipboard is left off, so nothing the user copies is recorded.
source "$(dirname "$0")/../lib.sh"
BENCH="$ROOT/scripts/dev/bench.sh"
ID="studio.sedra.mono.bench"
[[ -z "$("$BENCH" pid 2>/dev/null || true)" ]] || die "the bench copy is already running"
WORK="$(mktemp -d)"; trap '"$BENCH" stop >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT
swiftc -O "$ROOT/scripts/dev/winlist.swift" -o "$WORK/winlist"
for module in island command windows monitor shelf creative; do defaults write "$ID" "mono.module.$module.enabled" -bool true; done
defaults write "$ID" mono.module.clipboard.enabled -bool false
"$BENCH" launch >/dev/null; sleep 4
PID="$("$BENCH" pid)"; failed=0
panels() { "$WORK/winlist" "$PID" | grep -vE '^layer=(27|25) ' || true; }
check() { # name, action that opens, action that closes, smallest width and height
  local before seen width height
  before="$(panels)"
  "$BENCH" url "mono://action/$2" >/dev/null; sleep 0.6
  # The widest: macOS adds small windows of its own to the process (the
  # input indicator beside the caret).
  seen="$(panels | grep -vxF "${before:-none}" | sort -t= -k5,5 | awk -F'w=' '{ split($2, a, " "); if (a[1] > best) { best = a[1]; line = $0 } } END { print line }' || true)"
  "$BENCH" url "mono://action/$3" >/dev/null; sleep 0.6
  width="$(sed -n 's/.* w=\([0-9]*\).*/\1/p' <<<"$seen")"; height="$(sed -n 's/.* h=\([0-9]*\).*/\1/p' <<<"$seen")"
  if (( ${width:-0} >= $4 && ${height:-0} >= $5 )); then echo "ok    $1: $seen"; else echo "FAIL  $1: ${seen:-no window}"; failed=1; fi
}
check "Command"  command.toggle   command.toggle   400 100
check "Monitor"  monitor.toggle   monitor.toggle   400 300
check "Shelf"    shelf.toggle     shelf.toggle     300 200
check "Creative" creative.open    creative.open    300 200
# The menu bar panel, in a debug copy only: whole, its top not above the display.
if [[ "${MONO_BENCH_VARIANT:-release}" == debug ]]; then
  "$BENCH" url mono://debug/quickpanel/open >/dev/null; sleep 1
  seen="$("$WORK/winlist" "$PID" | grep '^layer=25 ' | head -1 || true)"
  "$BENCH" url mono://debug/quickpanel/close >/dev/null; sleep 0.6
  top="$(sed -nE 's/.* y=(-?[0-9]+) .*/\1/p' <<<"$seen")"; height="$(sed -nE 's/.* h=([0-9]+).*/\1/p' <<<"$seen")"
  if (( ${top:--1} >= 0 && ${height:-0} >= 300 )); then echo "ok    Menu bar panel: $seen"; else echo "FAIL  Menu bar panel: ${seen:-no window}"; failed=1; fi
fi
# The picker needs a window in front and the permission; the explanation needs neither.
check "Windows explanation" windows.allowAccess windows.allowAccess 300 150
[[ "$("$BENCH" state)" != hidden* ]] || { echo "FAIL  Island is hidden"; failed=1; }
exit "$failed"
