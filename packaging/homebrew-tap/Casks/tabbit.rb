cask "tabbit" do
  version "0.2.1"
  sha256 "4226a083300ca846efbd91fb1c8eb6f9f24316d81546ea23ba3536c83f8c4281"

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
