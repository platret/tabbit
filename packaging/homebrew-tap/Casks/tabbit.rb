cask "tabbit" do
  version "0.1.0"
  # PLACEHOLDER: replace with the real SHA-256 of Tabbit.dmg after the release build:
  #   scripts/release/update-cask.sh <version> <sha256>
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/platret/tabbit/releases/download/v#{version}/Tabbit.dmg"
  name "Tabbit"
  desc "Local AI autocomplete for every app"
  homepage "https://tabbit.alexplatret.com/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Tabbit.app"

  uninstall quit: "app.tabbit.Tabbit"

  zap trash: [
    "~/Library/Application Support/Tabbit",
    "~/Library/Caches/app.tabbit.Tabbit",
    "~/Library/HTTPStorages/app.tabbit.Tabbit",
    "~/Library/Preferences/app.tabbit.Tabbit.plist",
    "~/Library/Saved Application State/app.tabbit.Tabbit.savedState",
    "~/Library/WebKit/app.tabbit.Tabbit",
  ]
end
