# Security

## Reporting a problem

Please do not open a public issue. Use **Security ▸ Report a vulnerability** on the repository page: only the maintainer reads it.

Say which version, what you did and what happened. MONO is a free project without a team on call: there is no promised delay and no reward. You will be told when the report is read, and named in the notes of the fix if you wish.

Never include real clipboard content, passwords or keys in a report.

## What matters most

- An update that installs without MONO's signature, or an older version offered as new.
- Anything that lets another application or a web page make MONO act (`mono://` addresses).
- Clipboard content that leaves its folder, or a password recorded in spite of the rules in [docs/clipboard.md](docs/clipboard.md).
- A connection MONO makes without the user having turned it on, or that sends more than it declares.
- A file deleted or moved outside MONO's own folder.

## What is known and accepted

- A program already running under your account can read MONO's files and change its preferences, as it can for any application that is not sandboxed.
- The clipboard history is not encrypted by MONO.
- A web page can ask MONO to show its windows, to turn a module **off** or to pause the clipboard. It can turn nothing on, read nothing and delete nothing ([docs/security.md](docs/security.md)).

## Supported versions

The latest one.

## Is my copy genuine?

Releases are published only on the Releases page of this repository. Each comes with its SHA-256, in `SHA256SUMS`: it tells that a file arrived whole, not who made it.

MONO is not notarised by Apple. It is signed with its own certificate, the one in `packaging/community-certificate.pem`; `codesign -dvv /Applications/MONO.app` answers `Authority=MONO Community`. Anybody can make a certificate of that name, so the name alone proves nothing. To compare the certificate itself, in Terminal, from a copy of this repository:

```sh
codesign -d --extract-certificates=/tmp/mono-cert /Applications/MONO.app
openssl x509 -inform DER -in /tmp/mono-cert0 -noout -fingerprint -sha256
openssl x509 -in packaging/community-certificate.pem -noout -fingerprint -sha256
codesign --verify --deep --strict /Applications/MONO.app && echo whole
```

The two fingerprints must be the same, and the last line must say `whole`.

This version was built on a Mac and not by GitHub, so it has no proof of origin from GitHub. An update installed from inside MONO is checked another way: MONO refuses what does not carry its own update key ([docs/secure-updates.md](docs/secure-updates.md)).
