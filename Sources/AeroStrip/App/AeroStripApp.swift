// AeroStrip: a stage strip on top of the AeroSpace window manager.
// AeroSpace manages the windows (workspace = stage; hidden windows sit in a screen corner) and switches
// instantly. AeroStrip only draws the strip: one card per non-empty, unfocused
// workspace, most recent on top. After a switch the card of the workspace just left drops in from above.
// Clicking a card focuses its workspace.
import AppKit

@main
struct AeroStripApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = AeroStripController(configFile: .standard, layoutCache: .standard)
        LaunchCheck.waitForAeroSpace { controller.start() }
        withExtendedLifetime(controller) { app.run() }
    }
}
