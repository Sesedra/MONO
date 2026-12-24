#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the version and the checksum of a release into the Homebrew cask.
#
#   scripts/release/cask.sh dist/release/<version>-<build> [cask file]
#
# It refuses anything that is not a real release. It changes one local file.
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
OUT="${1:?usage: cask.sh dist/release/<version>-<build> [cask file]}"
CASK="${2:-$ROOT/packaging/homebrew-tap/Casks/mono-suite.rb}"
field() { plutil -extract "$1" raw -o - "$OUT/manifest.json"; }
[[ -f "$OUT/manifest.json" ]] || die "no manifest in $OUT"
[[ "$(field distributable)" == "true" ]] || die "$OUT is a rehearsal: a cask points to published releases only"
SHA="$(field files.0.sha256)"
[[ "$(shasum -a 256 "$OUT/$(field files.0.name)" | cut -d' ' -f1)" == "$SHA" ]] || die "the disk image is not the one of the manifest"
sed -i '' -e "s/^  version \".*\"/  version \"$(field version),$(field build)\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$CASK"
log "$CASK: $(field version), build $(field build)"
