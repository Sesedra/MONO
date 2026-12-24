#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs one command while holding this Mac's build lock, so that several
# worktrees never compile at the same time (two builds at once pushed the load
# average to 62).
#
#   scripts/dev/build-lock.sh swift build
#
# The lock is a directory shared by every worktree of the repository. It holds
# the owner's process id: a lock whose owner is gone is taken over.
set -euo pipefail
LOCK="$(cd "$(git rev-parse --git-common-dir)" && pwd)/mono-build.lock"
until mkdir "$LOCK" 2>/dev/null; do
  owner="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [[ -n "$owner" ]] && ! kill -0 "$owner" 2>/dev/null; then rm -f "$LOCK/pid"; rmdir "$LOCK" 2>/dev/null || true; continue; fi
  sleep 1
done
echo $$ > "$LOCK/pid"
trap 'rm -f "$LOCK/pid"; rmdir "$LOCK" 2>/dev/null || true' EXIT
"$@"
