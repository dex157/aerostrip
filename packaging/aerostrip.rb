cask "aerostrip" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/dex157/aerostrip/releases/download/v#{version}/AeroStrip-v#{version}.zip"
  name "AeroStrip"
  desc "Strip of workspace cards for the AeroSpace window manager"
  homepage "https://github.com/dex157/aerostrip"

  depends_on macos: :sonoma

  app "AeroStrip.app"

  uninstall quit: "io.github.dex157.aerostrip"

  zap trash: [
    "~/.config/aerostrip",
    "~/Library/Caches/io.github.dex157.aerostrip",
  ]

  caveats <<~EOS
    AeroStrip needs AeroSpace. To start them together, add this to aerospace.toml:
      after-startup-command = ['exec-and-forget open -a AeroStrip']
  EOS
end
