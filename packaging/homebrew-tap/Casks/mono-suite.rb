# frozen_string_literal: true

# Filled in by scripts/release/cask.sh in MONO's repository. While the checksum
# is all zeros, no version has been released and this cask cannot install.
cask "mono-suite" do
  version "0.5.0-beta.1,500"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/Sesedra/MONO/releases/download/v#{version.csv.first}/MONO-#{version.csv.first}.dmg"
  name "MONO Suite"
  name "MONO"
  desc "Menu bar utility suite with an Island, clipboard history and window layouts"
  homepage "https://github.com/Sesedra/MONO"

  # MONO updates itself (Sparkle), when the user has allowed it.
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
    "~/Library/Preferences/app.mono.MONO.plist",
    "~/Library/Preferences/studio.sedra.mono.plist",
  ]

  caveats <<~EOS
    MONO is not notarised by Apple. The first time, macOS will not open it:
    open it once, click Done, then System Settings > Privacy & Security >
    Open Anyway. Nothing else needs to be turned off.
  EOS
end
