# Homebrew tap for MONO Suite

MONO Suite (the application is named MONO) is a menu bar utility suite for macOS 14 and later, on Apple Silicon and Intel.

```sh
brew install --cask sesedra/tap/mono-suite
```

Update with `brew upgrade --cask mono-suite`, or let MONO update itself: Homebrew notices and does not install twice.

Remove with `brew uninstall --cask mono-suite`. Your data stays; add `--zap` to move it to the Trash as well.

The cask installs the disk image of MONO's releases and checks its SHA-256. MONO is not notarised by Apple: at the first opening, macOS asks you to agree in System Settings ▸ Privacy & Security. Problems with MONO belong in [MONO's repository](https://github.com/Sesedra/MONO).
