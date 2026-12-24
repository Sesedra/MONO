#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds MONO and assembles build/<Configuration>/MONO.app.
#
#   scripts/build.sh            Debug build
#   scripts/build.sh release    Release build (optimised)
#
# Environment:
#   MONO_SIGN_IDENTITY   codesign identity (default "-": ad-hoc)
#   MONO_SIGN_STYLE      developer-id (default) | community: a certificate of our own
#   MONO_UPDATE_PUBLIC_KEY  public half of the key that signs updates; by
#                        default the file packaging/sparkle-public-key.txt.
#                        Without it updates are unavailable, and a build signed
#                        with a Developer ID is refused (docs/secure-updates.md)
#   MONO_UNIVERSAL=1     also build x86_64 and produce a universal binary
#
# Requires only the Xcode Command Line Tools. No sudo, no network.

source "$(dirname "$0")/lib.sh"

CONFIG="${1:-debug}"
case "$CONFIG" in
  debug)   CONFIG_DIR="Debug" ;;
  release) CONFIG_DIR="Release" ;;
  *) die "unknown configuration '$CONFIG' (use: debug | release)" ;;
esac

# Only the app itself: the development tools in the package (snapshot
# renderer, clipboard bench) are not part of MONO.app, and some of them rely
# on debug-only hooks that do not exist in a Release compile.
SWIFT_FLAGS=(-c "$CONFIG" --product "$APP_NAME")

cd "$ROOT"
# The Command Line Tools linker prints a harmless warning about an Xcode-only
# search path; hide that one line and keep everything else.
compile() {
  local status
  set +e
  swift build "${SWIFT_FLAGS[@]}" "$@" 2>&1 | grep -v "ld: warning: search path"
  status="${PIPESTATUS[0]}"
  set -e
  [[ "$status" == "0" ]] || die "compilation failed"
}

# Before compiling: a build meant for others must know its updates.
UPDATE_KEY="${MONO_UPDATE_PUBLIC_KEY-$(cat "$ROOT/packaging/sparkle-public-key.txt" 2>/dev/null || true)}"
UPDATE_KEY="$(tr -d '[:space:]' <<<"$UPDATE_KEY")"
if [[ -n "$UPDATE_KEY" ]]; then
  # 32 bytes in base64: 43 characters and one "=".
  [[ "$UPDATE_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || die "the public key of updates is not an Ed25519 key in base64"
elif [[ "$SIGN_IDENTITY" != "-" || "${MONO_REQUIRE_UPDATE_KEY:-0}" == "1" ]]; then
  die "no public key for updates: this copy could never be updated (docs/secure-updates.md)"
else
  warn "no public key for updates: this copy will say that it cannot update itself"
fi

log "Compiling ($CONFIG)"
if [[ "${MONO_UNIVERSAL:-0}" == "1" ]]; then
  # One build per architecture, joined with lipo: asking SwiftPM for both at
  # once needs Xcode's build system, which the Command Line Tools lack.
  SLICES=()
  for arch in arm64 x86_64; do
    compile --arch "$arch" --scratch-path "$ROOT/.build/universal-$arch"
    SLICES+=("$(swift build -c "$CONFIG" --arch "$arch" --scratch-path "$ROOT/.build/universal-$arch" --show-bin-path)/$APP_NAME")
  done
  BINARY="$ROOT/.build/universal-$APP_NAME"
  lipo -create "${SLICES[@]}" -output "$BINARY"
else
  compile
  BINARY="$(swift build -c "$CONFIG" --show-bin-path)/$APP_NAME"
fi
[[ -x "$BINARY" ]] || die "expected executable not found at $BINARY"

APP="$BUILD_DIR/$CONFIG_DIR/$APP_NAME.app"
log "Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"
[[ "$CONFIG" == "release" ]] && strip -x "$APP/Contents/MacOS/$APP_NAME"

sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" \
    -e "s/__VERSION__/$VERSION/g" \
    -e "s/__BUILD__/$(build_number)/g" \
    -e "s|__UPDATE_PUBLIC_KEY__|$UPDATE_KEY|g" \
    "$ROOT/Resources/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist" || die "Info.plist is not valid"

[[ -f "$ROOT/Resources/MONO.icns" ]] || swift "$ROOT/scripts/make-icon.swift" "$ROOT/Resources"
cp "$ROOT/Resources/MONO.icns" "$APP/Contents/Resources/MONO.icns"

# Localisations. SwiftUI looks strings up in the app bundle's Localizable
# table. In the source tree a language may be split into several files
# (Localizable.strings plus Localizable+<area>.strings) so that people working
# in parallel do not edit the same file; they are merged into one table here.
for lproj in "$ROOT"/Resources/*.lproj; do
  dest="$APP/Contents/Resources/$(basename "$lproj")"
  mkdir -p "$dest"
  # Everything that is not part of the Localizable table is copied as is
  # (InfoPlist.strings for the permission prompts, for instance).
  for other in "$lproj"/*; do
    case "$(basename "$other")" in
      Localizable.strings|Localizable+*.strings) ;;
      *) cp -R "$other" "$dest/" ;;
    esac
  done
  : > "$dest/Localizable.strings"
  for part in "$lproj"/Localizable.strings "$lproj"/Localizable+*.strings; do
    [[ -f "$part" ]] || continue
    cat "$part" >> "$dest/Localizable.strings"
    printf '\n' >> "$dest/Localizable.strings"
  done
  plutil -lint -s "$dest/Localizable.strings" || die "invalid strings table in $(basename "$lproj")"
  # A key defined twice would silently shadow a translation: refuse it.
  # Compared byte for byte (LC_ALL=C): under a French locale, sort and uniq
  # treat "Shortcuts" and "Shortcuts…" as equal and report false duplicates.
  dupes="$(grep -oE '^"([^"\\]|\\.)*" = ' "$dest/Localizable.strings" | LC_ALL=C sort | LC_ALL=C uniq -d || true)"
  [[ -z "$dupes" ]] || die "duplicate keys in $(basename "$lproj"): $dupes"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Sparkle installs updates (docs/secure-updates.md). Its XPC services are for
# sandboxed applications; MONO is not one, and leaves them out with the headers.
log "Embedding Sparkle"
SPARKLE="$(find "$ROOT/.build" -path '*artifacts*' -type d -name Sparkle.framework -not -path '*/dSYMs/*' -print -quit)"
[[ -d "$SPARKLE" ]] || die "Sparkle.framework not found: run swift package resolve"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE" "$FRAMEWORK"
for extra in XPCServices Headers PrivateHeaders Modules; do
  rm -rf "$FRAMEWORK/$extra" "$FRAMEWORK/Versions/B/$extra"
done
cp "$(dirname "$(dirname "$(dirname "$SPARKLE")")")/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"

# From the inside out: a signature covers what it contains.
log "Signing (identity: $SIGN_IDENTITY)"
COMPONENTS=(
  "$FRAMEWORK/Versions/B/Autoupdate"
  "$FRAMEWORK/Versions/B/Updater.app"
  "$FRAMEWORK"
)
if [[ "${MONO_SIGN_STYLE:-developer-id}" == "community" ]]; then
  # A certificate MONO made for itself (docs/distribution.md), or none ("-").
  # macOS does not vouch for it, but recognises the next version as the same
  # application, so the user's permissions last.
  sign() { codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$@" 2>/dev/null || die "the certificate could not sign: is it in the keychain?"; }
  for component in "${COMPONENTS[@]}"; do sign "$component"; done
  sign --entitlements "$ROOT/packaging/MONO-community.entitlements" --identifier "$BUNDLE_ID" "$APP"
elif [[ "$SIGN_IDENTITY" == "-" ]]; then
  # A local build, ad hoc: no hardened runtime, so that it can be debugged.
  for component in "${COMPONENTS[@]}"; do codesign --force --sign - "$component" 2>/dev/null; done
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" 2>/dev/null
else
  # Developer ID: hardened runtime and secure timestamp, as notarisation requires.
  for component in "${COMPONENTS[@]}"; do
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$component"
  done
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT/packaging/MONO.entitlements" --identifier "$BUNDLE_ID" "$APP"
fi
codesign --verify --deep --strict "$APP" || die "signature verification failed"

log "Built $APP ($VERSION, build $(build_number), $(lipo -archs "$APP/Contents/MacOS/$APP_NAME"))"
