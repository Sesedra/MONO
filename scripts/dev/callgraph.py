#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
"""Summarises the main thread of a `sample` call graph.

    sample <pid> 20 1 -file /tmp/graph.txt          (or scripts/dev/bench.sh sample 20 /tmp/graph.txt)
    scripts/dev/callgraph.py /tmp/graph.txt --find "NSHostingView.layout()" "GraphHost.flushTransactions"
    scripts/dev/callgraph.py /tmp/graph.txt --tree 8

Prints the main thread's samples (total, idle in mach_msg, busy), then for
each text given after --find the samples spent in frames whose name contains
it, counted once per stack (the outermost match), as a share of the busy
samples. --tree N prints the frames with at least N samples.

A stripped Release binary shows MONO's own frames as "???": use the
"symbols" variant of the measurement copy (scripts/dev/bench.sh) to name them.
The raw files hold paths of the machine they were taken on: keep the
summaries, not the files.
"""
import re, sys
path = sys.argv[1]
finds = []
tree = 0
args = sys.argv[2:]
i = 0
while i < len(args):
    if args[i] == '--tree': tree = int(args[i+1]); i += 2
    elif args[i] == '--find': finds = args[i+1:]; break
    else: i += 1
lines = open(path, errors='replace').read().split('\n')
start = next(i for i, l in enumerate(lines) if l.startswith('Call graph:'))
# main thread block: first "Thread_" line until next line that starts a new thread (4 spaces + digits + " Thread_")
block = []
inmain = False
for l in lines[start+1:]:
    if re.match(r'^\s{4}\d+ Thread_', l):
        if inmain: break
        inmain = True
        block.append(l); continue
    if inmain:
        if not l.strip(): break
        block.append(l)
rx = re.compile(r'^(\s{4}[+!:| ]*?)(\d+) (.+?)(?:  \(in (.+?)\))?(?: \+ \d+)?(?:  \[0x[0-9a-f]+\])?(?:,.*)?$')
nodes = []  # (depth, count, name, lib)
for l in block:
    m = rx.match(l)
    if not m: continue
    depth = len(m.group(1))
    nodes.append((depth, int(m.group(2)), m.group(3).strip(), m.group(4) or ''))
total = nodes[0][1]
# leaf attribution: self count = count - sum(children counts)
selfc = []
for idx, (d, c, n, lib) in enumerate(nodes):
    child = 0
    for d2, c2, n2, _ in nodes[idx+1:]:
        if d2 <= d: break
        if d2 == min(x[0] for x in nodes[idx+1:idx+2]): pass
    # direct children: next nodes with depth > d until depth <= d; direct = those whose depth is the smallest depth > d encountered first
    j = idx + 1
    direct_depth = None
    while j < len(nodes) and nodes[j][0] > d:
        if direct_depth is None: direct_depth = nodes[j][0]
        if nodes[j][0] == direct_depth: child += nodes[j][1]
        j += 1
    selfc.append(c - child)
idle = sum(s for s, (d, c, n, lib) in zip(selfc, nodes) if n in ('mach_msg2_trap',) )
print(f'main thread: {total} samples, idle (mach_msg2_trap) {idle}, busy {total-idle} ({100*(total-idle)/total:.2f} %)')
busy = total - idle
if tree:
    base = nodes[0][0]
    for (d, c, n, lib) in nodes:
        if c >= tree and n not in ('mach_msg2_trap',):
            print(f'{c:6d} {100*c/busy:5.1f}%  {"." * ((d-base)//2 % 60)} {n[:110]} [{lib}]')
for f in finds:
    # inclusive: sum counts of topmost matching frames (not nested under another match)
    s = 0; skip_depth = None
    for (d, c, n, lib) in nodes:
        if skip_depth is not None and d > skip_depth: continue
        skip_depth = None
        if f in n:
            s += c; skip_depth = d
    print(f'{s:6d} {100*s/busy:5.1f}% of busy  {f}')
