#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes the .DS_Store that gives a disk image a tidy window.

    dmg-window.py output/.DS_Store left-item right-item

The usual way is to script the Finder, which needs a mounted writable image and
the Automation permission. The file is a small B-tree inside a buddy allocator;
one node is enough here, so it is written directly.
"""
import plistlib
import struct
import sys

WIDTH, HEIGHT, ICON = 540, 340, 128
WINDOW = "{{200, 160}, {%d, %d}}" % (WIDTH, HEIGHT)

output, left, right = sys.argv[1:]


def record(name, code, kind, data):
    if kind == b"blob":
        data = struct.pack(">I", len(data)) + data
    encoded = name.encode("utf-16-be")
    # Sorted by name without case, then by code: the order of the B-tree.
    return (name.lower(), code), struct.pack(">I", len(encoded) // 2) + encoded + code + kind + data


def plist(values):
    return plistlib.dumps(values, fmt=plistlib.FMT_BINARY)


def position(x, y):
    return struct.pack(">IIIHH", x, y, 0xFFFFFFFF, 0xFFFF, 0)


records = [
    record(".", b"bwsp", b"blob", plist({
        "ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False,
        "ShowPathbar": False, "ShowSidebar": False, "ContainerShowSidebar": False,
        "WindowBounds": WINDOW,
    })),
    # No background picture: the window follows the light or dark appearance.
    record(".", b"icvp", b"blob", plist({
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": float(ICON),
        "textSize": 13.0, "labelOnBottom": True, "showItemInfo": False,
        "showIconPreview": True, "gridSpacing": 100.0, "gridOffsetX": 0.0,
        "gridOffsetY": 0.0, "backgroundType": 0,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
    })),
    record(".", b"vSrn", b"long", struct.pack(">I", 1)),
    record(".", b"vstl", b"type", b"icnv"),
    record(left, b"Iloc", b"blob", position(140, 150)),
    record(right, b"Iloc", b"blob", position(400, 150)),
]
records.sort(key=lambda item: item[0])

# Blocks: 0 the allocator's own table, 1 the tree's description, 2 its only leaf.
PAGE = 4096
leaf = struct.pack(">II", 0, len(records)) + b"".join(data for _, data in records)
assert len(leaf) <= PAGE
tree = struct.pack(">IIIII", 2, 0, len(records), 1, PAGE)
# An address is an offset with the power of two of its size in the low bits.
blocks = [2048 | 11, 32 | 5, PAGE | 12]
table = struct.pack(">II", len(blocks), 0)
table += b"".join(struct.pack(">I", block) for block in blocks + [0] * (256 - len(blocks)))
table += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
# Free space: what the blocks above leave, one list per power of two.
for power in range(32):
    offsets = [1 << power] if power in (6, 7, 8, 9, 10) or 13 <= power <= 30 else []
    table += struct.pack(">I", len(offsets)) + b"".join(struct.pack(">I", offset) for offset in offsets)
assert len(table) <= 2048

image = bytearray(2 * PAGE)
image[0:32] = struct.pack(">4sIII16s", b"Bud1", 2048, 2048, 2048, bytes(16))
image[32:32 + len(tree)] = tree
image[2048:2048 + len(table)] = table
image[PAGE:PAGE + len(leaf)] = leaf
with open(output, "wb") as file:
    file.write(b"\x00\x00\x00\x01" + image)
