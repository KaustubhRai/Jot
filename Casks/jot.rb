# Homebrew cask for Jot. Install with:
#   brew tap kaustubhrai/jot https://github.com/KaustubhRai/Jot
#   brew install --cask kaustubhrai/jot/jot
# version and sha256 are updated automatically by .github/workflows/release.yml on each release.
cask "jot" do
  version "2"
  sha256 "7afc1302222d052c30043fc997428512f293317f5592ad31285045f49e427548"

  url "https://github.com/KaustubhRai/Jot/releases/download/v#{version}/Jot-#{version}.dmg"
  name "Jot"
  desc "Fast, minimal sticky notes that live in the menu bar"
  homepage "https://kaustubhrai.github.io/Jot/"

  depends_on macos: ">= :sonoma"

  app "Jot.app"

  # Jot isn't notarized yet; let it open without the Gatekeeper prompt.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Jot.app"]
  end

  uninstall quit: "local.jot.stickies"

  zap trash: "~/Library/Application Support/Jot"
end
