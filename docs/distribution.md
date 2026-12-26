# Distribution

**Decision of 2026-12-24: MONO Community, at no recurring cost.** No Apple Developer Program for now. MONO is distributed from a public GitHub repository, not notarised, and says so. The path through Apple is kept ready below for the day there is a budget.

## The community edition

| Piece | Free with | What it gives | What it does not |
| --- | --- | --- | --- |
| Universal application, disk image, update archive | `scripts/release/release.sh --community` | The same checks as a notarised release but Apple's | |
| Code signature | **MONO's own certificate**, made once by `scripts/release/community-identity.sh`. Without it, ad hoc | macOS takes each update for the same application: permissions last | Apple's trust. Gatekeeper asks the user to agree once |
| Signed updates | Sparkle and an EdDSA key | Nobody but the holder of the key can update an installed MONO | |
| Proof of origin | GitHub attestations, **only for files built by GitHub Actions**. A release built on a Mac has none, 0.5.0-beta.2 among them | Anyone can check from which commit a file was built, and that this repository built it | A review of what the code does |
| Builds and tests on other Macs | GitHub Actions, free for public repositories | macOS 15 and 26, Apple Silicon **and Intel** | macOS 14: no free machine |
| Site and list of versions | Vercel, free plan | `mono.sedra.studio` | See `site/README.md` for its limits |
| Homebrew | A personal tap | Installation by one command | The official repository, which wants notarised applications |

**Why not simply ad hoc.** Measured on 2026-12-24: signed ad hoc, a copy is known by its exact contents, and version 2 does not satisfy the requirement of version 1. macOS would ask for Accessibility, Screen Recording, Calendar and Automation again after *every* update. With our own certificate version 2 satisfies it. Moving from ad hoc to a certificate later costs the users their permissions once, so the certificate is better made before the first release.

**What the user meets.** At the first opening macOS says that it cannot verify MONO. The user opens it once, then agrees in System Settings ▸ Privacy & Security ▸ Open Anyway, with their password. It is Apple's own procedure, described by Apple. No document or script of MONO asks to turn off Gatekeeper or SIP, or to remove the quarantine mark. An update installed by Sparkle has no mark and does not ask again: Sparkle has checked its signature.

**Limits, to be said wherever MONO is offered**

- Apple has not looked at MONO. A Mac managed by an organisation may refuse it.
- "Damaged" is another message: the file is incomplete or not ours. Nobody should be told to open it. Download again, compare the SHA-256, and report it if it goes on.
- MONO opened from the disk image works but cannot update itself, and says so when asked to. It has to be copied to Applications first.
- Each copy downloaded by hand asks the question of the first opening again. An update from inside MONO does not.
- The hardened runtime is on, with one of its protections off: library validation, which takes an Apple team to accept Sparkle. A program that can already write inside `MONO.app` could replace a library there; the signature of the bundle would then be broken, which macOS does not check at every launch. A Developer ID removes this exception.
- Whoever takes over the GitHub account can replace the files of the page. Installed copies refuse them as updates; a newcomer who downloads them is protected only by comparing the certificate (`SECURITY.md`), and by the attestation when there is one.

### Making a community release

1. Once: the update key ([secure-updates.md](secure-updates.md)) and `scripts/release/community-identity.sh <backup folder>`. Commit the two public files in `packaging/`.
2. `VERSION`, `BUILD_NUMBER` (one more), `CHANGELOG.md`; commit; tag `v<version>`.
3. *Actions ▸ Release draft* on the tag, or on this Mac: `MONO_COMMUNITY_IDENTITY=<sha> scripts/release/release.sh --community`. Only files built by Actions can be attested, and Actions needs the certificate as a secret, which is the owner's decision. **0.5.0-beta.2 is built on a Mac and has no attestation.** On a Mac, build in a fresh clone of the *public* repository: `manifest.json` then names a commit that everybody can read. `packaging/release-notes.md` says where the files were built: keep it true.
4. Download the draft's `.zip` **and** `manifest.json` into one folder, then `scripts/release/appcast.sh --archive … --notes packaging/update-notes.md --channel beta --feed site/public/appcast.xml`. It refuses anything the manifest does not name.
5. Install the disk image on another Mac, downloaded with a browser. Update from the previous version.
6. Publish the release, then the site with the list of versions (last), then the tap (`scripts/release/cask.sh`).

### The day there is a Developer ID

Nothing is lost: same identifier, same preferences, same folder, same update key. The first notarised version is an ordinary update: Sparkle accepts a change of certificate when the EdDSA signature is right (proven with two certificates of our own by `update-e2e.sh`, see secure-updates.md). macOS asks for the permissions once more. Then `scripts/release/release.sh` without `--community`, and `release-notarised.yml`.

---

The rest of this page is that path. It does not describe the community edition: where it says that Gatekeeper must accept MONO, it speaks of a notarised one.

## Where things stand (2026-12-24)

| Step | State |
| --- | --- |
| Universal Release build (arm64, x86_64) | Working on this Mac. The Intel half starts on GitHub's Intel machines; nobody has used it by hand |
| Disk image, update archive, checksums, manifest | Working, exercised without a Developer ID |
| Developer ID signature, hardened runtime, time stamp | Written, **never executed**: there is no Developer ID. The hardened runtime runs with the community certificate |
| Notarisation, stapling, acceptance by Gatekeeper | Written, **never executed** |
| GitHub Actions | `ci.yml` runs: tests, and a start on macOS 15 and 26, Apple Silicon and Intel. The two workflows that make a release have **never run** |
| Homebrew | Tap prepared and exercised with a local test copy, **not published** |
| Installation on a second Mac | A trial version was opened on another Mac, after the warning of macOS. The checklist has **not** been done |

A rehearsal of this path, without a Developer ID, makes files named `UNSIGNED-not-for-distribution`. They must not be handed out; the community release, above, is what people download.

## One command

```sh
scripts/release/release.sh --check       # what is missing; builds nothing
scripts/release/release.sh --rehearsal   # the whole path without a Developer ID
scripts/release/release.sh               # the real release
```

The real release refuses to start unless every condition holds: clean tree, new version, build number above every `v*` tag, final identifier, licence, public key and address of the updates in `Info.plist`, valid Developer ID certificate, notary credentials that Apple accepts, active Gatekeeper. Then, in order, stopping at the first failure:

1. Universal build (`scripts/build.sh release`), signed from the inside out.
2. `scripts/dev/check-public.sh`: no experimental lyrics in the program.
3. `scripts/release/verify-app.sh`: for **every** program found in the bundle, both architectures, a minimum macOS no higher than promised, no path of the builder's home folder, a valid signature, Developer ID, hardened runtime, time stamp, one team, and only the expected entitlements.
4. The application is notarised and stapled; Apple's log is kept whatever the answer. Gatekeeper must answer "Notarized Developer ID".
5. The update archive is made from the stapled application, unpacked and compared.
6. The disk image is made, signed, notarised, stapled, mounted and compared.
7. Checksums and manifest.

| In `dist/release/<version>-<build>/` | |
| --- | --- |
| `MONO-<version>.dmg` | What people download, and what Homebrew installs |
| `MONO-<version>.zip` | What Sparkle installs. `scripts/release/appcast*.sh` signs this file |
| `SHA256SUMS`, `manifest.json` | Published with the release. The manifest names the commit, architectures, sizes and submission numbers |
| `checks.txt`, `notary-*.json` | What each check answered. Kept, not published |

A rehearsal writes to `dist/rehearsal/<version>-<build>/`. `scripts/package.sh` is a shortcut: a release when `MONO_SIGN_IDENTITY` is set, a rehearsal otherwise.

**Why a zip for Sparkle.** Sparkle accepts both. A zip has nothing to mount and is made after stapling, so the installed copy carries its ticket and opens without a network. `ditto` keeps the symbolic links of `Sparkle.framework`, without which its signature breaks.

**Why two notarisations.** A ticket on the image does not put one inside the copy that a person drags out of it. The application gets its own first.

**The window of the image** is written by `scripts/release/dmg-window.py` as a `.DS_Store`: two large icons, no toolbar, no picture. Scripting the Finder would have needed the Automation permission.

The contents of the image are the same for the same sources, dates included. The image file and the signatures are not identical from one run to the next: a checksum identifies one file, it does not prove two builds equal.

| Variable | Meaning |
| --- | --- |
| `MONO_SIGN_IDENTITY` | `Developer ID Application: …`, or the certificate's SHA-1 |
| `MONO_NOTARY_PROFILE` | Profile saved by `notarytool store-credentials` |
| `MONO_NOTARY_KEY`, `_KEY_ID`, `_ISSUER` | Instead of the profile: an App Store Connect team key (automation) |
| `MONO_UNIVERSAL` | `1` builds both architectures. The release script sets it |
| `MONO_BUNDLE_ID` | Identifier of a test copy. A release refuses anything but `studio.sedra.mono` |
| `SOURCE_DATE_EPOCH` | Date of the image's contents; the last commit otherwise |

`VERSION` holds the version shown (`0.5.0-beta.1`). `BUILD_NUMBER` decides which one is newer and only grows: raise it for every release, a beta included.

## Entitlements

The hardened runtime is required for notarisation. Apple's list ([Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime), read on 2026-12-24) has six exceptions and seven kinds of access. MONO needs two:

| Entitlement | For |
| --- | --- |
| `com.apple.security.automation.apple-events` | Asking to control Music and Spotify |
| `com.apple.security.personal-information.calendars` | Reading the next event |

Not needed, and refused by `verify-app.sh` if they appear:

- **Screen capture and Accessibility.** Neither is in Apple's list. They are permissions the user grants in System Settings, tied to MONO's signature.
- **Network, files.** Those entitlements belong to the App Sandbox, which MONO does not use.
- **Disabling library validation.** Sparkle's framework is signed by the same team as MONO, so it loads.
- **Sparkle's `Autoupdate` and `Updater.app`.** Sparkle's documentation signs them with the hardened runtime and no entitlement. Its XPC services are for sandboxed applications and are removed.

This is read from the documentation. That the prompts really appear in a hardened build is to be checked with the first Developer ID build: Calendar, Music, Spotify, a capture, a window placement.

## Steps for the owner: from nothing to a notarised MONO

Do them in order. Prices and pages were read on 2026-12-24.

**1. Join the Apple Developer Program.** [developer.apple.com/programs/enroll](https://developer.apple.com/programs/enroll/): 99 USD per membership year, shown in local currency during enrolment. An Apple Account with two-factor authentication is needed.

- *Individual*: legal name, address and telephone. Quickest. **Your legal name is in the signature and every user can read it.**
- *Organisation*: a registered legal entity, its D-U-N-S number, a public website and the authority to sign for it. The entity's name is in the signature. Trade names are not accepted.

Choose with care: Sparkle and the privacy permissions both rely on the team not changing.
*Check:* [developer.apple.com/account](https://developer.apple.com/account) shows an active membership and a Team ID (ten characters).

**2. Make a certificate request.** Open Keychain Access (search for it with Spotlight). Menu Keychain Access ▸ Certificate Assistant ▸ Request a Certificate From a Certificate Authority. Enter your address and a name such as "MONO Developer ID", leave the CA address empty, choose "Saved to disk".
*Check:* you have a `.certSigningRequest` file, and Keychain Access ▸ login ▸ Keys shows a new private key with that name. That key never leaves this Mac.

**3. Create the certificate.** [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates) ▸ Certificates ▸ + ▸ **Developer ID Application** (not "Installer", not "Apple Development"). Only the Account Holder may do it. If asked for an intermediary, choose **G2 Sub-CA**: the previous authority [stops on 1 February 2027](https://developer.apple.com/help/account/certificates/replace-developer-id-certificates). Upload the request, download the `.cer`.
*Check:* the page lists a Developer ID Application certificate. A G2 certificate is valid for one year: note the date. Applications already signed keep working after it.

**4. Install it.** Double-click the `.cer`, into the *login* keychain.
*Check:* `security find-identity -v -p codesigning` prints one line with `"Developer ID Application: … (TEAMID)"`. If it prints `0 valid identities found`, this Mac lacks Apple's intermediate certificate: download "Developer ID - G2" from [apple.com/certificateauthority](https://www.apple.com/certificateauthority/), double-click it, try again. Do not change any trust setting.

**5. Back it up.** In Keychain Access ▸ My Certificates, export the certificate with its key as a `.p12` with a strong password, and keep it offline. Never in the repository.
*Check:* the file is on another medium, the password is in your password manager.

**6. Make an app-specific password.** [account.apple.com](https://account.apple.com) ▸ Sign-In and Security ▸ App-Specific Passwords. It is for the notary service alone, and disappears if you change the password of your Apple Account.
*Check:* the list shows it.

**7. Save it in the Keychain.** Without `--password`, the command asks for it and it stays out of the shell's history:

```sh
xcrun notarytool store-credentials mono-notary --apple-id <your Apple ID> --team-id <TEAMID>
```

*Check:* it says the credentials were validated, and `xcrun notarytool history --keychain-profile mono-notary` answers without an error.

**8. Ask what is still missing.**

```sh
export MONO_SIGN_IDENTITY="Developer ID Application: … (TEAMID)"
export MONO_NOTARY_PROFILE=mono-notary
scripts/release/release.sh --check
```

*Check:* "Ready: every condition is met". macOS may ask to let `codesign` use the key during the release: that is the key of step 2.

**9. Make the release.** `scripts/release/release.sh`. Apple says most notarisations take less than five minutes.
*Check:* the last line names the folder, and `checks.txt` has `source=Notarized Developer ID` twice.

**10. Sign the update** with the key that stays on this Mac ([secure-updates.md](secure-updates.md)), fill in the cask with `scripts/release/cask.sh dist/release/<version>-<build>`, and go through the second Mac below. Publishing comes last, by hand.

## GitHub Actions

- `ci.yml`: tests on Apple Silicon and on an Intel runner, and a rehearsal. Read-only, no secret, so a pull request can leak nothing.
- `release.yml`: started by hand on a `v*` tag, builds a signed and notarised **draft**. A person publishes it.

Actions are pinned to a full commit. `ci.yml` has run; the workflows that make a release have not.

**Which keys go to GitHub.** The Developer ID and a notary key may, in the protected environment. **The Sparkle private key never does.** It stays in the Keychain of the owner's Mac, with an offline copy. An update needs both signatures: someone who takes over the GitHub account can sign an application, but no installed MONO accepts it. The price is one manual step per release: the owner downloads the draft's `.zip`, compares it with `SHA256SUMS`, signs it, adds the feed.

The first releases are better made on the owner's Mac: no Apple secret leaves it. To use the workflow later, create the environment `release` with yourself as required reviewer, limit it to tags `v*`, and add `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY_P8`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`. The notary key must be a **team** key: Apple says individual keys cannot use `notarytool`. Environments and their rules are limited in private repositories, depending on the plan: check that a run really waits for approval before adding a secret.

## Checklist: a second Mac with Gatekeeper active

A Mac, or a new user account on one, that never had MONO. Note its model, chip and macOS version.

- [ ] `spctl --status` says `assessments enabled`.
- [ ] Download the `.dmg` **with a browser**, from the draft. A copy by USB key or AirDrop may not be judged like a download.
- [ ] `shasum -a 256` of the file equals the line in `SHA256SUMS`.
- [ ] `xattr -p com.apple.quarantine <file>` prints something. Without it, this test proves nothing.
- [ ] The image opens on a window with MONO and Applications side by side.
- [ ] Drag MONO to Applications, eject the image, open MONO. macOS asks once whether to open an application from the Internet and says that Apple found no malicious software. **Any other message is a failure**: write it down, do not work around it.
- [ ] `spctl --assess -vv /Applications/MONO.app` says `accepted`, `source=Notarized Developer ID`.
- [ ] Turn the network off, delete MONO, install again from the same image, open it: it still opens (the ticket is inside).
- [ ] Open MONO straight from the image: it runs or explains itself, and offers no update it cannot install.
- [ ] Onboarding, then each permission once: Calendar, Music or Spotify, screen capture, Accessibility. Each prompt appears and MONO works after the answer.
- [ ] Turn on launch at login, restart, MONO is there.
- [ ] Install the previous version, then update from inside MONO: preferences, permissions and clipboard history are kept.
- [ ] On an Intel Mac, all of it again.
