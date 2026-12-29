cask "findra" do
  version "1.2.0"
  sha256 :no_check # Replace with SHA-256 from Findra-#{version}-macos-arm64.dmg.sha256 on release

  url "https://github.com/MOXHTech/findra-app/releases/download/v#{version}/Findra-#{version}-macos-arm64.dmg"
  name "Findra"
  desc "Fast native macOS file search powered by the findra index daemon"
  homepage "https://findra.top"

  depends_on macos: ">= :sequoia"
  depends_on arch: :arm64

  app "Findra.app"
  binary "#{appdir}/Findra.app/Contents/Resources/vendor-bin/findra"

  zap trash: [
    "~/Library/LaunchAgents/com.findra.app.plist",
    "~/Library/Preferences/com.findra.app.plist",
  ]
end
