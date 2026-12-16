cask "tabbit" do
  version "0.4.0"
  sha256 "f23429769f906b0fba6d08a0d2adc429a1c8af98647c8d58cd182f14e2fd9c39"

  url "https://github.com/platret/tabbit/releases/download/v#{version}/Tabbit.dmg"
  name "Tabbit"
  desc "Local AI autocomplete for nearly any app"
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
