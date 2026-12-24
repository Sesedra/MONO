#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Installs the Release build on this Mac.
#
#   scripts/install.sh              build Release, install, launch
#   scripts/install.sh --no-launch  install without launching
#
# Installs to /Applications when it is writable without sudo, otherwise to
# ~/Applications. Never asks for a password.

source "$(dirname "$0")/lib.sh"

LAUNCH=1
[[ "${1:-}" == "--no-launch" ]] && LAUNCH=0

"$ROOT/scripts/build.sh" release
APP="$BUILD_DIR/Release/$APP_NAME.app"

if [[ -w /Applications ]]; then DEST_DIR="/Applications"; else DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; fi
DEST="$DEST_DIR/$APP_NAME.app"

stop_running

log "Installing to $DEST"
rm -rf "$DEST"
ditto "$APP" "$DEST"
codesign --verify --strict "$DEST" || die "installed copy failed signature verification"

if (( LAUNCH )); then
  log "Launching"
  open "$DEST"
fi
log "Installed $APP_NAME $VERSION at $DEST"
