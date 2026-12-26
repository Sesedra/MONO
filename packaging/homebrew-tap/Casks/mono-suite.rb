# frozen_string_literal: true

# The version and the checksum are written by scripts/release/cask.sh in MONO's
# repository. A checksum of zeros means that no version is released yet.
cask "mono-suite" do
  version "0.5.0-beta.2,501"
  sha256 "8660ebd6ed3186acecd45f14093ef65092155ace372ceca2f033a6026839af1f"

  url "https://github.com/Sesedra/MONO/releases/download/v#{version.csv.first}/MONO-#{version.csv.first}.dmg"
  name "MONO Suite"
  name "MONO"
  desc "Menu bar utility suite with an Island, clipboard history and window layouts"
  homepage "https://github.com/Sesedra/MONO"

  livecheck do
    skip "Only betas so far; the version is written here at each release"
  end

  # MONO holds an updater (Sparkle), off until the user turns it on. Homebrew
  # then compares the version really installed, and never puts an older one back.
  auto_updates true
  depends_on macos: :sonoma

  app "MONO.app"

  # An update already downloaded by MONO is installed when MONO quits. Its
  # installer is stopped first, so that only Homebrew replaces the application.
  uninstall_preflight_steps do
    terminate_process "/Autoupdate studio.sedra.mono ", match: :full
  end

  uninstall quit:       "studio.sedra.mono",
            login_item: "MONO"

  zap trash: [
    "~/Library/Application Support/MONO",
    "~/Library/Caches/studio.sedra.mono",
    "~/Library/HTTPStorages/studio.sedra.mono",
    "~/Library/HTTPStorages/studio.sedra.mono.binarycookies",
    "~/Library/Preferences/app.mono.MONO.plist",
    "~/Library/Preferences/studio.sedra.mono.plist",
    "~/Library/Saved Application State/studio.sedra.mono.savedState",
  ]

  caveats <<~EOS
    MONO is a beta and is not notarised by Apple: Apple has not checked it.
    The first time, macOS says that it cannot verify it and does not open it.
      1. Open MONO once from Applications, and click Done (not Move to Trash).
      2. Within the hour: System Settings > Privacy & Security > Security >
         Open Anyway, then confirm with your password.
    Nothing needs to be turned off. If macOS says "damaged" instead, do not
    open it, and report it:
      https://github.com/Sesedra/MONO/issues/new/choose
  EOS
end
