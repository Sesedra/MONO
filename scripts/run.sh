#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Development loop: build (debug by default), stop any running MONO, launch the new one.
#
#   scripts/run.sh            build Debug and launch
#   scripts/run.sh release    build Release and launch

source "$(dirname "$0")/lib.sh"

CONFIG="${1:-debug}"
"$ROOT/scripts/build.sh" "$CONFIG"
[[ "$CONFIG" == "release" ]] && CONFIG_DIR="Release" || CONFIG_DIR="Debug"
APP="$BUILD_DIR/$CONFIG_DIR/$APP_NAME.app"

# Stop only MONO itself, and politely, so it can tear its modules down.
stop_running

log "Launching $APP"
open "$APP"
