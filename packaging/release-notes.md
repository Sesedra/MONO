MONO Suite Community Beta. A beta, not a stable version: tried by hand on one Mac only. Free, open source, for macOS 14 and later, Apple Silicon and Intel.

**Not notarised by Apple.** MONO has no budget for Apple's paid membership, so macOS will say that it cannot verify it. Drag it to Applications and eject the image first. To open it the first time: open it once, click Done, then System Settings ▸ Privacy & Security ▸ Open Anyway ([Apple's page](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)). If macOS says "damaged" instead, do not open it: download it again, compare it as below, and tell us if it goes on.

**Check it**: compare with `SHA256SUMS`, or `gh attestation verify MONO-*.dmg --repo Sesedra/MONO`.

**Beta**: keep what matters to you elsewhere too, and report what breaks.

**Already have MONO?** Quit it, drag the new one to Applications and choose Replace: settings and history stay.

What changed: [CHANGELOG.md](https://github.com/Sesedra/MONO/blob/main/CHANGELOG.md). What we know does not work: [KNOWN_ISSUES.md](https://github.com/Sesedra/MONO/blob/main/KNOWN_ISSUES.md). To report a problem: MONO Control ▸ About, or [the form](https://github.com/Sesedra/MONO/issues/new/choose).
