#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
"""The table of a folder of results of scripts/dev/motion.sh, in Markdown.

Each figure is the median of the medians of the rounds; between brackets, the
lowest and the highest of these medians. Two builds differ only when their
ranges do not overlap: anything else is said to be within the noise. A dash:
nothing to measure there (no change, or no valid round)."""
import json
import pathlib
import statistics
import sys

folder = pathlib.Path(sys.argv[1])
builds = {}
for path in sorted(folder.glob("*-round*.json")):
    index = path.name.split("-", 1)[0]
    builds.setdefault(index, []).append(json.loads(path.read_text()))
if not builds:
    sys.exit(f"no result in {folder}")


def rounds(reports, name, key):
    """One median for each valid round."""
    found = []
    for report in reports:
        for case in report["cases"]:
            for series in case["series"]:
                if series["name"] == name and case["wasVisible"] and series.get(key):
                    found.append(statistics.median(series[key]))
    return found


def missed(reports, name):
    found = []
    for report in reports:
        for case in report["cases"]:
            for series in case["series"]:
                if series["name"] == name and case["wasVisible"] and sum(series["framesExpected"]):
                    expected = sum(series["framesExpected"])
                    found.append(100 * (expected - sum(series["framesReceived"])) / expected)
    return found


def shown(values, digits=1):
    if not values:
        return "–"
    middle = statistics.median(values)
    if len(values) == 1:
        return f"{middle:.{digits}f}"
    return f"{middle:.{digits}f} ({min(values):.{digits}f} to {max(values):.{digits}f})"


def verdict(a, b):
    if not a or not b:
        return "–"
    if len(a) < 2 or len(b) < 2:
        return "one round: no verdict"
    if max(b) < min(a) or min(b) > max(a):
        low, high = statistics.median(a), statistics.median(b)
        return f"× {high / low:.2f}" if low > 0 else "differs"
    return "within the noise"


names = []
for reports in builds.values():
    for report in reports:
        for case in report["cases"]:
            for series in case["series"]:
                if series["name"] not in names:
                    names.append(series["name"])

print("**Simulated**: real run loop and display, no hand. Median of the rounds (lowest to highest round).\n")
for reports in builds.values():
    first = reports[0]
    loads = [value for report in reports for value in (report["loadBefore"][0], report["loadAfter"][0])]
    print(f"- `{first['label']}`: {len(reports)} round(s), "
          f"{'optimised' if first['isOptimised'] else 'NOT OPTIMISED'}, {first['displayMaximumFramesPerSecond']} Hz, "
          f"load average {min(loads):.1f} to {max(loads):.1f}"
          + (", Low Power Mode" if first["isLowPowerMode"] else "") + (", Reduce Motion" if first["reducesMotion"] else ""))
print()

energy = all(report["isEnergyUsable"] for reports in builds.values() for report in reports)
if len(builds) == 1:
    reports = next(iter(builds.values()))
    print("| One change | Processor, ms | Longest block, ms | Energy, mJ | Refreshes missed by the main thread, % | Change to next frame, ms |")
    print("| --- | --- | --- | --- | --- | --- |")
    for name in names:
        print(f"| {name} | {shown(rounds(reports, name, 'processorMilliseconds'))} "
              f"| {shown(rounds(reports, name, 'longestBlockMilliseconds'))} "
              f"| {shown(rounds(reports, name, 'energyMillijoules')) if energy else 'not usable'} "
              f"| {shown(missed(reports, name))} | {shown(rounds(reports, name, 'latencyMilliseconds'))} |")
else:
    a, b = list(builds.values())[:2]
    print("| One change | Measure | Before | After | Verdict |")
    print("| --- | --- | --- | --- | --- |")
    for name in names:
        rows = [("Processor, ms", "processorMilliseconds"), ("Longest block, ms", "longestBlockMilliseconds")]
        # Work, not time: a processor that has less to do runs slower, and a
        # block of the same work then lasts longer.
        rows += [("Work in all, M instructions", "totalMegaInstructions"), ("Work of the heaviest block", "blockMegaInstructions")]
        if energy:
            rows.append(("Energy, mJ", "energyMillijoules"))
        rows.append(("Change to next frame, ms", "latencyMilliseconds"))
        for title, key in rows:
            before, after = rounds(a, name, key), rounds(b, name, key)
            print(f"| {name} | {title} | {shown(before)} | {shown(after)} | {verdict(before, after)} |")
        before, after = missed(a, name), missed(b, name)
        print(f"| {name} | Refreshes missed, % | {shown(before)} | {shown(after)} | {verdict(before, after)} |")

print("\n| Case | Build | Footprint before, MB | After | Changes |")
print("| --- | --- | --- | --- | --- |")
for reports in builds.values():
    for case in reports[0]["cases"]:
        same = [c for report in reports for c in report["cases"] if c["name"] == case["name"]]
        print(f"| {case['name']} | `{reports[0]['label']}` "
              f"| {shown([c['footprintBeforeMegabytes'] for c in same])} "
              f"| {shown([c['footprintAfterMegabytes'] for c in same])} | {case['changes']} |")
everything = [c for rs in builds.values() for r in rs for c in r["cases"]]
print(f"\nRounds thrown away and made again: {sum(c['discarded'] for c in everything)}, "
      f"of which {sum(c['discardedForPointer'] for c in everything)} because a real pointer came over the window, "
      "the others because it was covered.")
invalid = [f"{c['name']} (`{r['label']}`)" for rs in builds.values() for r in rs for c in r["cases"] if not c["wasVisible"]]
if invalid:
    print("\nNot valid, disturbed too often (window covered, display asleep, or a pointer over it): " + ", ".join(invalid))
