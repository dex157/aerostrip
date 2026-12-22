import AppKit

/// AeroStrip has nothing to show without AeroSpace, so say what is missing instead of running invisibly.
enum LaunchCheck {
    enum Problem: Equatable { case notInstalled, notResponding }

    static func problem(isInstalled: Bool, isResponding: () -> Bool) -> Problem? {
        guard isInstalled else { return .notInstalled }
        return isResponding() ? nil : .notResponding
    }

    /// Calls `start` on the main queue once AeroSpace answers. Alerts if it still does not after `grace` seconds:
    /// AeroSpace may launch AeroStrip before it is ready to answer.
    static func waitForAeroSpace(grace: TimeInterval = 5, then start: @escaping () -> Void) {
        let deadline = Date().addingTimeInterval(grace)
        DispatchQueue.global(qos: .userInitiated).async {
            var found = check()
            while found == .notResponding, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.25)
                found = check()
            }
            DispatchQueue.main.async {
                guard let found else { start(); return }
                present(found)
                waitForAeroSpace(grace: 15, then: start)
            }
        }
    }

    private static func check() -> Problem? {
        problem(isInstalled: FileManager.default.isExecutableFile(atPath: Aero.executable),
                isResponding: { Aero.focusedWorkspace() != nil })
    }

    /// Returns when the user wants to try again; quits the app otherwise.
    private static func present(_ problem: Problem) {
        let alert = NSAlert()
        switch problem {
        case .notInstalled:
            Log.warn("launch", "aerospace not found at \(Aero.executable)")
            alert.messageText = "AeroSpace is not installed"
            alert.informativeText = "AeroStrip shows the workspaces of the AeroSpace window manager and needs its "
                + "“aerospace” command. Install AeroSpace with Homebrew, then try again."
            alert.addButton(withTitle: "Try Again")
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "How to Install")
        case .notResponding:
            Log.warn("launch", "aerospace does not respond")
            alert.messageText = "AeroSpace is not responding"
            alert.informativeText = "AeroStrip shows the workspaces of the AeroSpace window manager. Open AeroSpace "
                + "and make sure it is enabled."
            alert.addButton(withTitle: "Open AeroSpace")
            alert.addButton(withTitle: "Quit")
        }
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if problem == .notResponding, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "bobko.aerospace") {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://github.com/nikitabobko/AeroSpace#installation")!)
            present(problem)
        default:
            exit(0)
        }
    }
}
