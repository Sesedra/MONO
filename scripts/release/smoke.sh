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
[[ "${CI:-}" == "true" ]] || die "for continuous integration only: it opens MONO under its real identifier"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-smoke.XXXXXX")"; MOUNT="$WORK/image"; mkdir "$MOUNT"
trap 'pkill -f "^$WORK/MONO.app" || true; hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; rm -rf "$WORK"' EXIT
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$DMG"
ditto "$MOUNT/MONO.app" "$WORK/MONO.app"
codesign --verify --deep --strict "$WORK/MONO.app"
swiftc -O "$ROOT/scripts/dev/winlist.swift" -o "$WORK/winlist"
open -n "$WORK/MONO.app"
sleep 15
PID="$(pgrep -f "^$WORK/MONO.app/Contents/MacOS/MONO" | head -1 || true)"
[[ -n "$PID" ]] || { ls -t "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | head -3; die "MONO does not run"; }
"$WORK/winlist" "$PID" | tee "$WORK/windows"
grep -q '^layer=' "$WORK/windows" || die "MONO runs and shows nothing"
echo "macOS $(sw_vers -productVersion), $(uname -m): MONO runs, $(grep -c '^layer=' "$WORK/windows") windows, $(ps -o rss= -p "$PID" | awk '{ printf "%.0f MB", $1 / 1024 }')"
