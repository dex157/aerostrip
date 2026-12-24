import AppKit
import ApplicationServices

/// The Accessibility permission, without which the Dock does not show its badges to AeroStrip.
enum DockAccess {
    /// Asks for the permission unless it is given.
    static func request() {
        guard let target = accessibilityConstant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let allApplications = accessibilityConstant("kAXTrustedCheckTargetAllApplications") else {
            // Before macOS 27.3 the system has its own dialog.
            if !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) { warn() }
            return
        }
        // Access to chosen apps is not enough: macOS lets the user choose the Dock, but then refuses every read.
        guard !AXIsProcessTrustedWithOptions([target: allApplications] as CFDictionary) else { return }
        warn()
        // Not on the main queue: it would stand still until the alert is closed, and the strip with it.
        RunLoop.main.perform { present() }
    }

    private static func warn() {
        Log.warn("badges", "no Accessibility permission, so no Dock badges: see \"Permissions\" in the README")
    }

    /// Since macOS 27.3 the system shows its dialog only to apps that Apple approved as assistive.
    private static func present() {
        let alert = NSAlert()
        alert.messageText = "AeroStrip needs a permission to show Dock badges"
        alert.informativeText = """
            macOS gives it only together with control of your entire Mac. AeroStrip uses it to read the badges in the Dock, \
            to resize hidden windows for their previews, and for nothing else.

            In System Settings, remove AeroStrip from the list if it is there. Then click +, choose AeroStrip and \
            “Override System Protections”.

            If you do not need the badges, set badges.enabled = false in the config.
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Nil before macOS 27.3. The constants are looked up by name because releases are built with an older SDK, which does
    /// not declare them.
    private static func accessibilityConstant(_ name: String) -> CFString? {
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT, which Swift does not import
        return dlsym(anyLibrary, name)?.load(as: Unmanaged<CFString>?.self)?.takeUnretainedValue()
    }
}
