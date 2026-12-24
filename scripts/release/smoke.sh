#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Installs MONO from a disk image into a temporary folder, opens it, and says
# whether it lives and shows the Island. For the machines of continuous
# integration: it refuses to run on a Mac where somebody uses MONO.
#
#   scripts/release/smoke.sh path/to/MONO.dmg
#
# It proves that the program starts on this system and this processor. It does
# not prove what Gatekeeper asks a person, nor that every feature works.
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
DMG="${1:?usage: smoke.sh path/to/MONO.dmg}"
[[ -f "$DMG" ]] || die "no such file: $DMG"
[[ "${CI:-}" == "true" ]] || die "for continuous integration only: it opens MONO under its real identifier"
# The real path: a program opened by macOS is listed under it.
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/mono-smoke.XXXXXX")" && pwd -P)"; MOUNT="$WORK/image"; mkdir "$MOUNT"
trap 'pkill -f "^$WORK/MONO.app" || true; hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; rm -rf "$WORK"' EXIT
# Not quiet: a refusal has to be read. Busy machines need a second try.
for attempt in 1 2 3; do
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$DMG" && break
  (( attempt < 3 )) || die "the disk image does not open"
  sleep 5
done
ditto "$MOUNT/MONO.app" "$WORK/MONO.app"
codesign --verify --deep --strict "$WORK/MONO.app"
swiftc -O "$ROOT/scripts/dev/winlist.swift" -o "$WORK/winlist"
open -n "$WORK/MONO.app"
sleep 15
PID="$(pgrep -f "^$WORK/MONO.app/Contents/MacOS/MONO" | head -1 || true)"
if [[ -z "$PID" ]]; then
  ps -axo pid,comm | grep -i "MONO" | grep -v grep || true
  ls -t "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | grep -i "^MONO" | head -3 || true
  log show --last 1m --style compact --predicate 'process == "MONO" OR (process == "launchservicesd" AND eventMessage CONTAINS "sedra")' 2>/dev/null | tail -15 || true
  die "MONO does not run"
fi
"$WORK/winlist" "$PID" | tee "$WORK/windows"
# What a person would see. Uploaded by the workflow.
screencapture -x "$ROOT/screen.png" 2>/dev/null || warn "no picture of the screen"
grep -q '^layer=' "$WORK/windows" || die "MONO runs and shows nothing"
# 27 is the level of the Island. These machines have no notch: a tab at the top.
grep -q '^layer=27 ' "$WORK/windows" || die "the Island is not on the screen"
awk -F'[= ]' '/^layer=0 / { if ($6 < 20) { print "a window is under the menu bar: " $0; bad = 1 } } END { exit bad }' "$WORK/windows" || die "a window is out of reach"
echo "macOS $(sw_vers -productVersion), $(uname -m): MONO runs, $(grep -c '^layer=' "$WORK/windows") windows, $(ps -o rss= -p "$PID" | awk '{ printf "%.0f MB", $1 / 1024 }')"
