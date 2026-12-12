cask "macfreeup" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/seba2390/MacFreeUp/releases/download/v#{version}/MacFreeUp-v#{version}-macos-universal.zip"
  name "MacFreeUp"
  desc "Find what uses disk space and free it safely"
  homepage "https://github.com/seba2390/MacFreeUp"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sonoma"

  app "MacFreeUp.app"

  # The app is not notarized yet; without this, macOS blocks its first launch.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MacFreeUp.app"]
  end

  zap trash: [
    "~/Library/Caches/.MacFreeUp-deleting",
    "~/Library/Preferences/com.seba2390.MacFreeUp.plist",
    "~/Library/Saved Application State/com.seba2390.MacFreeUp.savedState",
  ]
end
