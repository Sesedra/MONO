#!/bin/bash
# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes the certificate MONO signs its community releases with. Free, made on
# this Mac, vouched for by nobody: Gatekeeper still asks the user to agree at
# the first opening. What it brings: macOS recognises each update as the same
# application, so the permissions the user gave stay given.
#
#   scripts/release/community-identity.sh <backup folder>
#
# Run it once, yourself: it adds a key to your login keychain, and macOS may ask
# for your password. The folder receives one file, protected by a password you
# choose: keep it twice, off this Mac. The key is written nowhere else.
#
# If it is lost, a new one works, and every user is asked for the permissions
# again, once. If it is stolen, the thief still cannot make an update: that
# takes the EdDSA key (docs/secure-updates.md).
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
BACKUP="${1:?usage: community-identity.sh <backup folder>}"
[[ -d "$BACKUP" && -w "$BACKUP" ]] || die "not a folder I can write to: $BACKUP"
case "$(cd "$BACKUP" && pwd -P)/" in "$(cd "$ROOT" && pwd -P)"/*) die "choose a folder outside the repository" ;; esac
PUBLIC="$ROOT/packaging/community-certificate.pem"
[[ ! -e "$PUBLIC" ]] || die "$PUBLIC exists: MONO already has its certificate. Another one would cost every user their permissions"
FILE="$BACKUP/MONO-community-certificate.p12"
[[ ! -e "$FILE" ]] || die "$FILE exists already"
[[ -t 0 ]] || die "run it in a terminal: it asks for a password"

printf 'Password for the backup file (12 characters or more): '; IFS= read -rs PASSWORD; echo
printf 'Again: '; IFS= read -rs AGAIN; echo
[[ "$PASSWORD" == "$AGAIN" ]] || die "they differ"
(( ${#PASSWORD} >= 12 )) || die "too short"

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mono-identity.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/c.cnf" <<'C'
[req]
distinguished_name = d
x509_extensions = e
prompt = no
[d]
CN = MONO Community
[e]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 7300 -config "$WORK/c.cnf" -keyout "$WORK/key.pem" -out "$WORK/public.pem" 2>/dev/null
export PASSWORD
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/public.pem" -name "MONO Community" -out "$WORK/c.p12" -passout env:PASSWORD
# security has no other way to take it; the command lives for an instant.
security import "$WORK/c.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null || die "the keychain refused it"
cp "$WORK/c.p12" "$FILE"; chmod 600 "$FILE"
( umask 022; cp "$WORK/public.pem" "$PUBLIC"; chmod 644 "$PUBLIC" )
SHA="$(/usr/bin/openssl x509 -in "$PUBLIC" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
log "Done."
echo "  backup:   $FILE   (copy it to a second place off this Mac)"
echo "  public:   $PUBLIC   (commit it)"
echo "  to sign:  export MONO_COMMUNITY_IDENTITY=$SHA"
