#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Did the Island's look change between two commits? Renders its scenes at
# both and reports the pixels that differ and where they are.
#
#   scripts/dev/pictures.sh 0d421f7              a commit against this tree
#   scripts/dev/pictures.sh 0d421f7 ../p-motion  … against another worktree
#   scripts/dev/pictures.sh 0d421f7 . island-expanded   only the scenes so named
#
# The first commit is rendered twice, more than a minute apart: what differs
# between these two (the clock, what moves) is left out, and the share left
# out is printed. The figures of this Mac are fixed, in the copies compared. Pictures at rest, off screen: they
# say nothing of a movement, a material or a shadow. Exit status 1 when
# something differs.
source "$(dirname "$0")/../lib.sh"
[[ $# -ge 1 ]] || { sed -n '4,17p' "$0"; exit 2; }
BEFORE="$1" AFTER="${2:-.}" FILTER="${3:-island}"
WORK="$BUILD_DIR/Motion/pictures"

mkdir -p "$BUILD_DIR/Motion"
if [[ -f "$BUILD_DIR/Motion/pid" ]] && kill -0 "$(cat "$BUILD_DIR/Motion/pid")" 2>/dev/null; then die "motion.sh or pictures.sh is running here"; fi
echo $$ > "$BUILD_DIR/Motion/pid"
trap 'rm -f "$BUILD_DIR/Motion/pid"' EXIT
export MONO_MOTION_HELD=1
"$ROOT/scripts/dev/motion.sh" --build-only "$BEFORE" "$AFTER"
rm -rf "$WORK"; mkdir -p "$WORK/before" "$WORK/again" "$WORK/after" "$WORK/marked"
DIFF="$BUILD_DIR/Motion/picdiff"
if [[ ! -x "$DIFF" || "$ROOT/scripts/dev/picdiff.swift" -nt "$DIFF" ]]; then
  swiftc -O "$ROOT/scripts/dev/picdiff.swift" -o "$DIFF" 2>&1 | grep -v "ld: warning: search path" >&2 || true
fi

draw() {
  log "rendering: $2"
  "$BUILD_DIR/Motion/$1/build/release/MonoSnapshots" "$WORK/$2" "$FILTER" > "$WORK/$2.log" || die "rendering failed: $WORK/$2.log"
}
# The three renders start more than a minute apart: every clock has moved.
start=$SECONDS; draw a before
while (( SECONDS - start < 62 )); do sleep 1; done
start=$SECONDS; draw b after
while (( SECONDS - start < 62 )); do sleep 1; done
draw a again
status=0
"$DIFF" "$WORK/before" "$WORK/again" "$WORK/after" "$WORK/marked" || status=$?
[[ $status != 1 ]] || log "marked pictures: $WORK/marked"
exit $status
