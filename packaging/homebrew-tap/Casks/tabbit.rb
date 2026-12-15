cask "tabbit" do
  version "0.2.0"
  sha256 "51198c23174daf4aa5146ad9db250ec378d357820392865736b34eb14b34ee44"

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
