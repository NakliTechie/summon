# frozen_string_literal: true

# Homebrew Cask for Summon — sovereign native macOS launcher.
#
# From 0.9.5 the app is Developer ID signed and notarized by Apple, so Gatekeeper
# opens it with no quarantine workaround.
#
# Tap: naklitechie/homebrew-tap → Casks/summon.rb
#   brew install --cask naklitechie/tap/summon
#
# Local dry-run: `make cask-local` injects a file:// url + the local zip's sha256.

cask "summon" do
  version "0.9.5"
  sha256 "4ade49b439ba8771e8a6beaf918a776fcc847b07c873cb248502c3306cdafe5d"

  url "https://github.com/NakliTechie/summon/releases/download/v#{version}/Summon-#{version}.zip"
  name "Summon"
  desc "Sovereign native launcher — no account, no server, no telemetry"
  homepage "https://github.com/NakliTechie/summon"

  depends_on macos: :sonoma

  app "Summon.app"

  zap trash: [
    "~/Library/Application Support/Summon",
    "~/Library/Preferences/tech.nakli.Summon.plist",
  ]
end
