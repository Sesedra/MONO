#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Shared settings for MONO's scripts. Sourced, never executed.
# Nothing here needs sudo, touches global configuration, or uses the network.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MONO"
# Settled on 2026-12-24, before the first public version. Changing it again
# would reset users' preferences and permissions. Until 0.4.0: app.mono.MONO.
BUNDLE_ID="${MONO_BUNDLE_ID:-studio.sedra.mono}"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"

# Signing identity. "-" means ad-hoc: runs on this Mac, is not a Developer ID
# signature and cannot be notarised.
SIGN_IDENTITY="${MONO_SIGN_IDENTITY:--}"

# Build number: the file BUILD_NUMBER. It only ever grows, because Sparkle compares it
# to know which version is newer. Not the commit count: that would start again
# from 1 in another repository. scripts/release/ checks it before a release.
build_number() { tr -d '[:space:]' < "$ROOT/BUILD_NUMBER"; }

log()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Stops the running copy with this bundle identifier, politely, and no other
# program that happens to have the same name.
stop_running() {
  local pids id
  pids="$(running_copies)"
  [[ -n "$pids" ]] || return 0
  log "Stopping the running $APP_NAME"
  # "app.mono.MONO" is MONO up to 0.4.0.
  for id in "$BUNDLE_ID" app.mono.MONO; do
    [[ "$id" == "$BUNDLE_ID" || "$BUNDLE_ID" == "studio.sedra.mono" ]] || continue
    osascript -e "tell application id \"$id\" to if it is running then quit" >/dev/null 2>&1 || true
  done
  sleep 0.5
  pids="$(running_copies)"; [[ -z "$pids" ]] || kill -TERM $pids 2>/dev/null || true
  for _ in $(seq 1 30); do [[ -n "$(running_copies)" ]] || return 0; sleep 0.1; done
  warn "$APP_NAME is still running"
}

running_copies() {
  local pid app id
  for pid in $(pgrep -x "$APP_NAME" || true); do
    app="$(ps -o comm= -p "$pid" 2>/dev/null | sed -n 's|^\(.*\.app\)/Contents/MacOS/.*|\1|p')"
    id="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null || true)"
    # Up to 0.4.0 MONO was app.mono.MONO: the same application, the same data.
    [[ "$id" == "$BUNDLE_ID" || ( "$BUNDLE_ID" == "studio.sedra.mono" && "$id" == "app.mono.MONO" ) ]] && echo "$pid"
  done
  return 0
}
