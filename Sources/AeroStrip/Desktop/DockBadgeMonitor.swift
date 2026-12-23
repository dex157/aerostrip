import AppKit

/// Reads the Dock's badges every 1.5 s for as long as it exists. The labels are keyed by the path of the app.
///
/// They come from `lsappinfo`, which needs no permission. The Dock itself shows them only to an app that may control the
/// whole Mac: macOS 27.3 does not accept the Dock as the target of a narrower Accessibility permission.
final class DockBadgeMonitor {
    private let timer: DispatchSourceTimer

    /// `onRead` is called on the main queue after every successful read.
    init(onRead: @escaping ([String: String]) -> Void) {
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "aerostrip.dock-badges", qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(1500), leeway: .milliseconds(150))
        var reported = false
        timer.setEventHandler {
            if let badges = Self.readBadges() {
                DispatchQueue.main.async { onRead(badges) }
            } else if !reported {
                reported = true
                Log.warn("badges", "cannot read the Dock badges from lsappinfo")
            }
        }
        timer.resume()
    }

    deinit { timer.cancel() }

    private static func readBadges() -> [String: String]? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let arguments = apps.flatMap { ["info", "-long", "-only", "pid", "-only", "StatusLabel", "\($0.processIdentifier)"] }
        guard let output = commandOutput(of: "/usr/bin/lsappinfo", arguments),
              let labels = badgeLabels(inAppInfo: String(decoding: output, as: UTF8.self)) else { return nil }
        let badges = apps.compactMap { app in
            app.bundleURL.flatMap { url in labels[app.processIdentifier].map { (url.standardizedFileURL.path, $0) } }
        }
        return Dictionary(badges, uniquingKeysWith: { first, _ in first })
    }
}

/// The labels by process in what `lsappinfo` printed, or nil when it names no process. Every app takes a few lines:
///
///     "pid"=1633
///     "StatusLabel"={ "label"="3" }
func badgeLabels(inAppInfo output: String) -> [pid_t: String]? {
    var labels: [pid_t: String] = [:]
    var current: pid_t?
    for line in output.split(whereSeparator: \.isNewline) {
        if let pid = line.wholeMatch(of: #/"pid"=(\d+)/#)?.1 {
            current = pid_t(pid)
        } else if let current, let label = line.wholeMatch(of: #/"StatusLabel"=\{ "label"="(.*)" \}/#)?.1 {
            let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { labels[current] = text }
        }
    }
    return current == nil ? nil : labels
}
