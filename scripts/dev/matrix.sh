#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# CPU and memory of the measurement copy in the situations of iteration 04, in
# SERIES series (3). One launch per situation, 6 samples of 2 s each, the
# Island's real state confirmed by bench.sh. Prints a Markdown table.
#
#   scripts/dev/bench.sh build && scripts/dev/matrix.sh
source "$(dirname "$0")/../lib.sh"
B="$ROOT/scripts/dev/bench.sh"; ID="studio.sedra.mono.bench"
trap '"$B" stop >/dev/null 2>&1 || true' EXIT
modules() { # the modules that are on
  for m in island command windows monitor shelf creative; do
    if [[ ",$1," == *",$m,"* ]]; then defaults write "$ID" "mono.module.$m.enabled" -bool true
    else defaults write "$ID" "mono.module.$m.enabled" -bool false; fi
  done
  defaults write "$ID" mono.module.clipboard.enabled -bool false
}
measure() { # name, modules, widgets, playing?, open|rest, action to run
  modules "$2"; "$B" widgets "$3" >/dev/null; "$B" launch >/dev/null 2>&1; sleep 5
  [[ -z "$4" ]] || "$B" player playing >/dev/null 2>&1
  [[ "$5" != open ]] || "$B" open >/dev/null 2>&1
  [[ -z "${6:-}" ]] || "$B" url "mono://action/$6" >/dev/null
  sleep 2
  local cpu state mem
  cpu="$("$B" cpu 6)"; mem="$("$B" mem)"
  state="$(sed -n 's/^state //p' <<<"$cpu")"
  echo "| $SERIE | $1 | $(sed -nE 's/^avg ([0-9.]+) max ([0-9.]+).*/\1 % | \2 %/p' <<<"$cpu") | $mem | $state |"
  "$B" stop >/dev/null
}
ALL=island,command,windows,monitor,shelf,creative
echo "| Series | Situation | CPU mean | CPU max | Memory | Island |"; echo "| --- | --- | --- | --- | --- | --- |"
for SERIE in $(seq 1 "${SERIES:-3}"); do
  measure "At rest, the seven modules but Clipboard" "$ALL" all "" rest
  measure "At rest, Island alone" island all "" rest
  measure "Island open, everything, a track playing" "$ALL" all play open
  measure "Island open, Monitor off" island,command,shelf,creative all play open
  measure "Monitor panel open" "$ALL" all "" rest monitor.toggle
  measure "Every module off" none all "" rest
done
