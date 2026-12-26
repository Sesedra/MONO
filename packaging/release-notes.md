**The first public version of MONO Suite, and a beta.** It has been tried by hand by one person, on one Mac (MacBook Pro M1 Pro, macOS 26.7). Everywhere else, expect surprises, keep what matters to you in another place too, and tell us what breaks.

MONO Suite is an independent, free and open source project, created by Sedra Rabe in Madagascar: a menu bar application for macOS 14 and later, Apple Silicon and Intel, in English and French. Seven modules, each with its own switch: a panel around the notch or at the top of the screen (Island), a keyboard launcher, a clipboard history, window placement, a system monitor, a shelf for files, and tools for colours and screenshots. No account, no telemetry, and no connection until you turn on a feature that needs one.

## Before you install: Apple has not checked MONO

**MONO is not notarised by Apple.** That takes a paid membership, which this project does not have. macOS will therefore say that it cannot verify MONO, and will not open it the first time. That is expected. If you would rather not trust it, do not install it: the source is here, and you can [build it yourself](https://github.com/Sesedra/MONO#build-from-source).

1. Download `MONO-0.5.0-beta.2.dmg` below, open it, drag MONO to Applications, then eject the image.
2. Open MONO from Applications. macOS refuses. Click **Done**, not "Move to Trash".
3. Open System Settings ▸ Privacy & Security, scroll down to Security, click **Open Anyway**, then confirm with your password. The button is there for about an hour after step 2.

This is [Apple's own procedure](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac). Nothing else has to be turned off, and nobody should ask you to. A Mac managed by a company or a school may refuse.

If macOS says that MONO **is damaged**, that is not expected: do not open it. Download it again, compare it as below, and [tell us](https://github.com/Sesedra/MONO/issues/new/choose) if it goes on.

<!-- HOMEBREW: visible only once the tap is public. Remove this line and the one that closes it.

**With Homebrew**: `brew install --cask sesedra/tap/mono-suite`, then steps 2 and 3, which stay the same.

HOMEBREW -->

## Check your download

```sh
shasum -a 256 ~/Downloads/MONO-0.5.0-beta.2.dmg
```

The answer must be the one on the line of that file in `SHA256SUMS`, below. It tells you that the file arrived whole. To check that the copy in Applications carries MONO's own certificate:

```sh
codesign --verify --deep --strict -R='certificate leaf = H"b013f0ab7a0e0754721897fe5b539fec8080c267"' /Applications/MONO.app && echo "signed by MONO"
```

These files were built on the maintainer's Mac, not by GitHub: GitHub therefore gives no proof of origin (attestation) for them.

## Updates

<!-- UPDATE LIST: when the signed list is at https://mono.sedra.studio/appcast.xml, replace this paragraph with:
MONO can look for new versions if you turn it on in MONO Control ▸ Updates. It is off at first. Nothing is downloaded or installed until you press the button.
-->
**The list of versions that MONO reads is not published yet.** If you turn on MONO Control ▸ Updates today, it answers "The list of versions could not be read". Your copy is fine, and nothing has been changed. Until the list is there, new versions are on this page. To install one by hand: quit MONO, drag the new copy to Applications and choose Replace. Your settings and your history stay.

## Known issues

What we know does not work, and what nobody has tried yet (Intel, macOS 14, 15 and 27, several displays, Spotify, VoiceOver): [KNOWN_ISSUES.md](https://github.com/Sesedra/MONO/blob/main/KNOWN_ISSUES.md). What is new: [CHANGELOG.md](https://github.com/Sesedra/MONO/blob/main/CHANGELOG.md).

To report a problem: MONO Control ▸ About ▸ Report a Problem, or [the form](https://github.com/Sesedra/MONO/issues/new/choose). A security problem goes [here, in private](https://github.com/Sesedra/MONO/security/advisories/new).

The `.zip` is the file that updates from inside MONO will use. For a first installation, take the `.dmg`.
