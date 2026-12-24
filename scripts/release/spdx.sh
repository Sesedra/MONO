#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# The two lines that say under which licence a source file is.
#
#   scripts/release/spdx.sh            lists the files that lack them; status 1 if any
#   scripts/release/spdx.sh --apply    adds them
#
# To be applied once, after the merges and the owner's confirmation of the
# licence. Running it again changes nothing. It covers Swift, shell, Python and
# the Homebrew template; strings tables and property lists are covered by LICENSE.
set -euo pipefail
cd "$(dirname "$0")/../.."
exec python3 -I - "${1:-}" <<'PY'
import pathlib, sys
apply = sys.argv[1] == "--apply"
if sys.argv[1] not in ("", "--apply"):
    sys.exit("usage: scripts/release/spdx.sh [--apply]")
LINES = ("SPDX-FileCopyrightText: 2026 The MONO contributors", "SPDX-License-Identifier: GPL-3.0-or-later")
MARKS = {".swift": "//", ".sh": "#", ".py": "#", ".template": "#"}
paths = [pathlib.Path("Package.swift")]
for folder in ("Sources", "Tests", "scripts", "packaging"):
    paths += [p for p in pathlib.Path(folder).rglob("*") if p.is_file() and not p.is_symlink() and p.suffix in MARKS]
missing = 0
for path in sorted(paths):
    text = path.read_bytes().decode("utf-8")
    if any(line.lstrip("/# ").startswith("SPDX-License-Identifier:") for line in text.splitlines()[:12]):
        continue
    missing += 1
    print(path)
    if not apply:
        continue
    mark = MARKS[path.suffix]
    header = "".join(f"{mark} {line}\n" for line in LINES)
    first, newline, rest = text.partition("\n")
    # These must stay the first line: the shell and SwiftPM read them.
    if first.startswith("#!") or first.startswith("// swift-tools-version"):
        text = first + "\n" + header + rest
    else:
        # A blank line keeps the header apart from the file's own comment.
        text = header + "\n" + text
    path.write_bytes(text.encode("utf-8"))  # permissions are kept
print(f"{missing} files " + ("changed" if apply else "without a licence line"), file=sys.stderr)
sys.exit(0 if apply or not missing else 1)
PY
