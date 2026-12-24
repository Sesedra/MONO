#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Says whether an application holds something no public version may hold.
#
#   scripts/dev/check-public.sh path/to/MONO.app
#
# It reads the program itself, not the way it was built.
set -euo pipefail
BINARY="${1:?usage: check-public.sh path/to/MONO.app}/Contents/MacOS/MONO"
[[ -f "$BINARY" ]] || { echo "no program at $BINARY" >&2; exit 2; }
# `grep -c` reads to the end: with `-q`, pipefail would report a broken pipe.
if [[ "$(LC_ALL=C grep -a -c -i 'lrclib' "$BINARY" || true)" != "0" ]]; then
  echo "online lyrics (LRCLIB) are in $BINARY" >&2
  exit 1
fi
# A program without the known servers would mean that this check looks at the
# wrong place.
[[ "$(LC_ALL=C grep -a -c 'api.open-meteo.com' "$BINARY" || true)" != "0" ]] || { echo "the check found no server at all in $BINARY" >&2; exit 2; }
echo "public: no online lyrics in $BINARY"
