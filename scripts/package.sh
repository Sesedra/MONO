#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Packages MONO: the disk image, the update archive, checksums, a manifest.
#
#   scripts/package.sh
#
# With MONO_SIGN_IDENTITY set this is a real release; without it, a rehearsal
# whose files are named UNSIGNED. Everything is in scripts/release/release.sh.
set -euo pipefail
if [[ -z "${MONO_SIGN_IDENTITY:-}" || "${MONO_SIGN_IDENTITY:-}" == "-" ]]; then set -- --rehearsal; else set --; fi
exec "$(dirname "$0")/release/release.sh" "$@"
