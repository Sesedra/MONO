#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
"""Makes a COPY of the tree measurable by scripts/dev/motion.sh: gives the
snapshot tool its --bench option, fixed system figures in its scenes, and lets `monoSpringy` be told it is hovered.
Does nothing to a tree that already has them."""
import pathlib
import re
import sys

tree = pathlib.Path(sys.argv[1])

main = tree / "Sources/MonoSnapshots/main.swift"
text = main.read_text()
if '"--bench"' not in text:
    anchor = 'let arguments = Array(CommandLine.arguments.dropFirst())\n'
    if anchor not in text:
        sys.exit("motion-prepare: main.swift is not the one expected")
    main.write_text(text.replace(
        anchor, anchor + 'if arguments.first == "--bench" { InteractionBench.run(Array(arguments.dropFirst())) }\n'))

# Compared pictures must not hold the load of this Mac at that moment.
for scenes in (tree / "Sources/MonoSnapshots").glob("Scenes+*.swift"):
    text = scenes.read_text()
    if "sampler: SystemSampler()" in text:
        scenes.write_text(text.replace("sampler: SystemSampler()", "sampler: BenchFixedSampler()"))

lively = tree / "Sources/MonoDesignSystem/Lively.swift"
text = lively.read_text()
found = re.search(r"private struct SpringyModifier: ViewModifier \{.*?\n\}\n", text, re.S)
if found and "monoInteractionOverride" not in found.group():
    old = found.group()
    new = old.replace(
        "    @ViewState private var isHovered = false\n",
        "    @Environment(\\.monoInteractionOverride) private var override\n"
        "    @ViewState private var isPointed = false\n"
        "    private var isHovered: Bool { isPointed || override.contains(.hovered) }\n",
    ).replace(".onHover { isHovered = $0 }", ".onHover { isPointed = $0 }")
    if new.count("isPointed") != 3:
        sys.exit("motion-prepare: SpringyModifier is not the one expected; make it read monoInteractionOverride")
    lively.write_text(text.replace(old, new))
    print("    (this copy: monoSpringy made to obey monoInteractionOverride)")
elif not found and not any(
    "monoInteractionOverride.contains(.hovered)" in path.read_text()
    for path in (tree / "Sources/MonoDesignSystem").glob("*.swift")
):
    print("    warning: nothing that swells reads monoInteractionOverride: "
          "the rows of the Lyrics button and the coin may measure nothing", file=sys.stderr)
