#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
"""What an endurance run (scripts/dev/endurance.sh) left behind, in Markdown.

The drift is the slope of a line through every sample taken at rest after the
first tenth of the rounds: caches fill once, a leak does not stop."""
import csv
import pathlib
import re
import statistics
import sys

folder = pathlib.Path(sys.argv[1])
rows = [{k: (v if k == "kind" else float(v)) for k, v in row.items()} for row in csv.DictReader(open(folder / "samples.csv")) if row["wakeups"]]
if len(rows) < 10:
    sys.exit("too few samples")
hours = (rows[-1]["time"] - rows[0]["time"]) / 3600
rounds = int(rows[-1]["round"])
print(f"{hours:.1f} hours, {rounds} rounds, {sum(r['kind'] == 'sleep' for r in rows)} with a simulated sleep; "
      f"{sum(r['kind'] == 'away' for r in rows)} samples while somebody used the Mac.\n")


def slope(points):
    xs, ys = zip(*points)
    mx, my = statistics.mean(xs), statistics.mean(ys)
    spread = sum((x - mx) ** 2 for x in xs)
    return sum((x - mx) * (y - my) for x, y in points) / spread if spread else 0


played = [r for r in rows if r["kind"] in ("plain", "sleep")]
late = played[len(played) // 10:]
print("| At rest after a round | First ten, median | Last ten, median | Highest | Drift per 100 rounds |")
print("| --- | --- | --- | --- | --- |")
for title, key, unit, digits in [("Footprint, MB", "footprint", 1048576, 1), ("Resident, MB", "rss", 1048576, 1),
                                 ("Threads", "threads", 1, 0), ("Open files", "files", 1, 0)]:
    values = [r[key] / unit for r in played]
    drift = slope([(r["round"], r[key] / unit) for r in late]) * 100
    print(f"| {title} | {statistics.median(values[:10]):.{digits}f} | {statistics.median(values[-10:]):.{digits}f} "
          f"| {max(values):.{digits}f} | {drift:+.2f} |")
costs = [(b["cpu_ns"] - a["cpu_ns"]) / 1e6 for a, b in zip(rows, rows[1:]) if a["kind"] == b["kind"] == "plain"]
if len(costs) >= 20:
    tenth = max(5, len(costs) // 10)
    print(f"| Processor for a round, ms | {statistics.median(costs[:tenth]):.0f} | {statistics.median(costs[-tenth:]):.0f} | {max(costs):.0f} | |")
quiet = [(a, b) for a, b in zip(rows, rows[1:]) if a["kind"] == b["kind"] == "away"]
if quiet:
    cpu = sum(b["cpu_ns"] - a["cpu_ns"] for a, b in quiet) / 1e9
    seconds = sum(b["time"] - a["time"] for a, b in quiet)
    print(f"\nHidden, nobody served, {seconds / 60:.0f} minutes: processor {cpu / seconds * 100:.3f} %, "
          f"{sum(b['wakeups'] - a['wakeups'] for a, b in quiet) / seconds:.2f} wake-ups a second.")
lines = [line for line in (folder / "lines.txt").read_text().splitlines() if line.startswith("exercise: done")]
if lines:
    counts = [tuple(map(int, re.findall(r"\d+", line))) for line in lines]
    print("\n| What is left at rest | First round | Last round | Least to most |\n| --- | --- | --- | --- |")
    for index, name in enumerate(["Widgets started", "Widgets awake", "Layers of the Island", "Windows", "Windows shown"]):
        column = [c[index] for c in counts]
        print(f"| {name} | {column[0]} | {column[-1]} | {min(column)} to {max(column)} |")
if (folder / "leaks.txt").exists():
    print("\n`leaks`: " + "; ".join((folder / "leaks.txt").read_text().splitlines()))
if (folder / "verdict.txt").exists():
    print("\n" + "; ".join((folder / "verdict.txt").read_text().splitlines()))
