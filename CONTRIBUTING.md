# Contributing to MONO

Thank you for looking. MONO is one light, native menu bar application. Most of the work is in keeping it so.

## Helping without writing code

This is what the beta needs most.

- **Say what you saw on your Mac**, working or not: the form ["It works (or not) on my Mac"](https://github.com/Sesedra/MONO/issues/new?template=compatibility.yml). Intel, macOS 14 and 15, external displays, Spotify and VoiceOver have not been tried by a person.
- **Report what breaks**, after a look at the [known issues](KNOWN_ISSUES.md): MONO Control ▸ About ▸ Report a Problem.
- **Correct a text**, in English or in French.

Everything here is public. Leave out clipboard content, file names, addresses, and look at a screenshot before you attach it. A security problem goes through [SECURITY.md](SECURITY.md), which is private.

## Before writing code

Open an issue first for anything larger than a fix. A feature can be refused because it weighs too much or does not belong, even when it is well made.

## Build and test

You need macOS 14 or later and the Command Line Tools with Swift 6 (`xcode-select --install`). Xcode is not required.

```sh
scripts/bootstrap.sh   # checks what is needed, installs nothing
scripts/run.sh         # builds a debug copy, quits a running MONO, opens the new one
scripts/test.sh        # the whole suite (use it instead of a bare `swift test`)
```

[docs/architecture.md](docs/architecture.md) explains how the modules fit together, [docs/testing.md](docs/testing.md) what the tests prove and what they do not.

The project builds without Xcode. Three consequences:

- Write `@ViewState`, never `@State`; no `@Entry`, `@Animatable` or `#Preview`. Their macros ship with Xcode only.
- Tests use Swift Testing, not XCTest.
- No asset catalog and no `.xcstrings`.

## What a change must respect

- **No telemetry, ever.** A new server, or a new parameter sent to one, is discussed before it is written ([docs/network.md](docs/network.md)).
- **Public macOS APIs only.**
- **Nothing runs while nothing is shown.** No polling where the system can notify.
- **No invented data** in the interface.
- **Features do not import each other.** What one needs from another goes through an adapter in `MonoApp`.
- **Colours, spacing and motion** come from `MonoDesignSystem`.
- **English in the code, French in the same change** (`Resources/fr.lproj`). If you do not write French, say so in the pull request.
- **Never log** a search, a window title, a file name or clipboard content.
- **A test** for what you fix or add. Say what you could not test.

Comments mention identifiers such as `QA3-60` or `D21`: rows and decisions of a private register kept before the project became public. The comment beside each says what matters.

## Code from elsewhere

Write original code. If you must copy or adapt code, say so in the pull request, keep its notice at the top of the file, and add it to [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). Its licence must be compatible with GPL-3.0-or-later: MIT, BSD, Apache-2.0, MPL-2.0 (without its "incompatible" notice) and GPL-3.0 are; code without a licence, "source available" code and the Commons Clause are not. The same holds for images, sounds and fonts.

If a tool wrote part of your change, you answer for it as for your own.

## Licence of what you send

Your contribution is published under the licence of the project, GPL-3.0-or-later. You keep your copyright. There is no agreement to sign.

Certify that you may send it by adding a line to each commit (`git commit -s`):

```
Signed-off-by: Your Name <your address>
```

It means the [Developer Certificate of Origin 1.1](https://developercertificate.org). The name can be a pseudonym and the address GitHub's private one, but they are public for good.

## Conduct

Be courteous and speak about the work. The maintainer may hide a message, close a discussion or block an account that is not.
