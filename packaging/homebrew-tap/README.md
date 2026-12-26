# Homebrew tap for MONO Suite

MONO Suite (the application is named MONO) is a menu bar utility suite for macOS 14 and later, on Apple Silicon and Intel. It is a beta, tried by hand on one Mac.

```sh
brew install --cask sesedra/tap/mono-suite
```

Write this long name the first time: Homebrew then trusts this one application, and not the whole tap.

**MONO is not notarised by Apple.** macOS will not open it the first time. Open it once, click Done, then System Settings ▸ Privacy & Security ▸ Open Anyway, within the hour ([Apple's page](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)). Homebrew leaves the mark that makes macOS ask, and nothing here removes it. For the same reason MONO is not in Homebrew's own repository, which takes only applications that Apple has notarised.

Update with `brew upgrade --cask mono-suite`. MONO will be able to update itself once its list of versions is published: Homebrew then notices, and does not install twice.

Remove with `brew uninstall --cask mono-suite`. Your data stays; add `--zap` to move it to the Trash as well.

The cask installs the disk image of [MONO's releases](https://github.com/Sesedra/MONO/releases) and checks its SHA-256. Problems with MONO belong in [MONO's repository](https://github.com/Sesedra/MONO).
