#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# What each interaction with the open Island costs, on an optimised build of
# the snapshot tool; with two builds, one against the other, alternated.
#
#   scripts/dev/motion.sh                          this tree
#   scripts/dev/motion.sh 0d421f7 .                a commit against this tree
#   scripts/dev/motion.sh 0d421f7 ../p-motion      … against another worktree (read, never written)
#
#   --rounds N    times each build is run, alternated (default 3)
#   --reps N      repetitions of each change in one run (default 20)
#   --filter X    only the cases whose name contains X (hover, coin, open-close, …)
#   --out FOLDER  where the raw JSON goes (default build/Motion/results/<date>)
#   --summary FOLDER   only print the table of results already there
#   --build-only  stop once built (build/Motion/a and b): for pictures.sh
#
# SIMULATED: real run loop and display, no hand (see InteractionBench.swift).
# An almost transparent window stands on the display meanwhile; it lets every
# click through. Leave the display on, or the run is marked not valid.
#
# Each tree is copied under build/Motion; the bench of THIS tree is laid over
# the copy, so both builds are measured by the same code. Before the commit
# that made `monoSpringy` obey `monoInteractionOverride`, the Lyrics button
# and the coin cannot be told they are hovered: the copy, and only the copy,
# then gets that one line.
source "$(dirname "$0")/../lib.sh"

ROUNDS=3 REPS=20 FILTER="" OUT="" SUMMARY="" BUILD_ONLY=0 TREES=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --rounds) ROUNDS="$2"; shift 2 ;;
    --reps) REPS="$2"; shift 2 ;;
    --filter) FILTER="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --summary) SUMMARY="$2"; shift 2 ;;
    --build-only) BUILD_ONLY=1; shift ;;
    -h|--help) sed -n '4,26p' "$0"; exit 0 ;;
    -*) die "unknown option $1" ;;
    *) TREES+=("$1"); shift ;;
  esac
done
if [[ -n "$SUMMARY" ]]; then exec python3 "$ROOT/scripts/dev/motion-table.py" "$SUMMARY"; fi
[[ ${#TREES[@]} -gt 0 ]] || TREES=(.)
[[ ${#TREES[@]} -le 2 ]] || die "one build, or two"

WORK="$BUILD_DIR/Motion"
mkdir -p "$WORK"
# One at a time in a worktree: a second run would replace the builds of the first.
if [[ -z "${MONO_MOTION_HELD:-}" ]]; then
  if [[ -f "$WORK/pid" ]] && kill -0 "$(cat "$WORK/pid")" 2>/dev/null; then die "another run is under way here (process $(cat "$WORK/pid"))"; fi
  echo $$ > "$WORK/pid"
  trap 'rm -f "$WORK/pid"' EXIT
fi
[[ -n "$OUT" || $BUILD_ONLY == 1 ]] || OUT="$WORK/results/$(date +%Y%m%d-%H%M%S)"
[[ $BUILD_ONLY == 1 ]] || { mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"; }

BINARIES=() LABELS=()
for index in "${!TREES[@]}"; do
  tree="${TREES[$index]}"
  slot="$WORK/$([[ $index == 0 ]] && echo a || echo b)"
  rm -rf "$slot/incoming"; mkdir -p "$slot/incoming" "$slot/tree"
  if [[ -d "$tree" ]]; then
    from="$(cd "$tree" && git rev-parse --show-toplevel)"
    label="$(git -C "$from" rev-parse --short HEAD)"
    [[ -z "$(git -C "$from" status --porcelain -- Sources Package.swift)" ]] || label="$label+changes"
    rsync -a --exclude .git --exclude .build --exclude build --exclude dist --exclude "/.[!g]*/" "$from/" "$slot/incoming/"
  else
    label="$(git -C "$ROOT" rev-parse --short "$tree^{commit}")" || die "neither a folder nor a commit: $tree"
    git -C "$ROOT" archive "$tree" | tar -x -C "$slot/incoming"
  fi
  cp "$ROOT"/Sources/MonoSnapshots/InteractionBench*.swift "$slot/incoming/Sources/MonoSnapshots/"
  python3 "$ROOT/scripts/dev/motion-prepare.py" "$slot/incoming"
  # By content: a file that did not change is not compiled again.
  rsync -rlp --checksum --delete "$slot/incoming/" "$slot/tree/"
  rm -rf "$slot/incoming"
  log "building $label, optimised"
  ( cd "$ROOT" && scripts/dev/build-lock.sh swift build --package-path "$slot/tree" -c release -Xswiftc -DDEBUG \
      --scratch-path "$slot/build" --product MonoSnapshots 2>&1 ) > "$slot/build.log" \
    || { grep -E "error" "$slot/build.log" | head -20 >&2; die "$label does not build (whole log: $slot/build.log)"; }
  BINARIES+=("$slot/build/release/MonoSnapshots"); LABELS+=("$label")
done
[[ $BUILD_ONLY == 0 ]] || exit 0
if [[ ${#LABELS[@]} == 2 && "${LABELS[0]}" == "${LABELS[1]}" ]]; then LABELS[1]="${LABELS[1]}-again"; fi

for round in $(seq 1 "$ROUNDS"); do
  # A B, then B A: a drift of the machine does not always favour the same one.
  order=("${!BINARIES[@]}")
  if (( round % 2 == 0 && ${#BINARIES[@]} == 2 )); then order=(1 0); fi
  for index in "${order[@]}"; do
    log "round $round of $ROUNDS: ${LABELS[$index]}"
    "${BINARIES[$index]}" --bench ${FILTER:+"$FILTER"} --reps "$REPS" --label "${LABELS[$index]}" \
      --json "$OUT/$index-${LABELS[$index]}-round$round.json" > "$OUT/$index-${LABELS[$index]}-round$round.txt" \
      || die "the bench failed: $OUT/$index-${LABELS[$index]}-round$round.txt"
  done
done
python3 "$ROOT/scripts/dev/motion-table.py" "$OUT" | tee "$OUT/table.md"
log "raw results: $OUT"
