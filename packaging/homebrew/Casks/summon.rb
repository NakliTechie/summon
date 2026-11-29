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
  sha256 "19436c4d7190eb276a805f747daebdff6c6a386fdc52db6399e6d169221e5035"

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
