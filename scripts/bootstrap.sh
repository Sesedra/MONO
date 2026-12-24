#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Checks that this Mac can build MONO. It installs nothing and changes nothing:
# when something is missing it prints the command to run yourself.

source "$(dirname "$0")/lib.sh"

status=0
ok()      { printf '  \033[32m✓\033[0m %s\n' "$*"; }
missing() { printf '  \033[31m✗\033[0m %s\n' "$*"; status=1; }
note()    { printf '  \033[33m•\033[0m %s\n' "$*"; }

log "Checking prerequisites"

os_major="$(sw_vers -productVersion | cut -d. -f1)"
if (( os_major >= 14 )); then ok "macOS $(sw_vers -productVersion)"; else missing "macOS 14 or later is required (found $(sw_vers -productVersion))"; fi

arch="$(uname -m)"
if [[ "$arch" == "arm64" ]]; then ok "Apple Silicon ($arch)"; else note "Intel Mac ($arch): supported by the code, not routinely tested"; fi

if xcode-select -p >/dev/null 2>&1; then
  ok "Developer tools at $(xcode-select -p)"
else
  missing "Xcode Command Line Tools are not installed. Run: xcode-select --install"
fi

if command -v swift >/dev/null 2>&1; then
  swift_version="$(swift --version 2>&1 | sed -n 's/.*Swift version \([0-9]*\.[0-9]*\).*/\1/p' | head -1)"
  swift_major="${swift_version%%.*}"
  if (( ${swift_major:-0} >= 6 )); then ok "Swift $swift_version"; else missing "Swift 6.0 or later is required (found ${swift_version:-unknown}). Update the Command Line Tools."; fi
else
  missing "swift not found. Run: xcode-select --install"
fi

for tool in codesign hdiutil iconutil plutil shasum; do
  if command -v "$tool" >/dev/null 2>&1; then ok "$tool"; else missing "$tool not found (part of macOS / Command Line Tools)"; fi
done

if xcodebuild -version >/dev/null 2>&1; then
  ok "Full Xcode available ($(xcodebuild -version | head -1))"
else
  note "Full Xcode not installed. Not needed to build, test or package MONO."
  note "It is needed for SwiftUI previews, Instruments and XCTest."
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application"; then
  ok "Developer ID signing identity found"
else
  note "No Developer ID identity: builds are ad-hoc signed (fine locally, not distributable)."
fi

echo
if (( status == 0 )); then
  log "Ready. Build and launch with: scripts/run.sh"
else
  die "Resolve the items marked ✗ above, then run this script again."
fi
