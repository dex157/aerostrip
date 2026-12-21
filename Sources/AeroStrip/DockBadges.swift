import AppKit
import ApplicationServices

/// Main-thread cache for application badges. Only the polling queue talks to the Dock.
final class DockBadges {
    private let queue = DispatchQueue(label: "aerostrip.dock-badges", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var generation = 0
    private var labels: [String: String] = [:]

    func label(for applicationURL: URL) -> String? {
        labels[applicationURL.standardizedFileURL.path]
    }

    func start(onChange: @escaping () -> Void) {
        guard timer == nil else { return }
        let generation = self.generation
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(1500), leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            guard let labels = Self.readDockLabels() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation, self.labels != labels else { return }
                self.labels = labels
                onChange()
            }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        generation += 1
        timer?.cancel()
        timer = nil
        labels.removeAll()
    }

    private static func readDockLabels() -> [String: String]? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        guard let children = app.value(kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        let attributes = [kAXSubroleAttribute, kAXURLAttribute, "AXStatusLabel"] as CFArray
        var labels: [String: String] = [:]
        for list in children {
            guard let role = list.value(kAXRoleAttribute) as? String else { return nil }
            guard role == kAXListRole else { continue }
            guard let items = list.value(kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            for item in items {
                var result: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(item, attributes, [], &result) == .success,
                      let values = result as? [AnyObject], values.count == 3,
                      !attributeReadFailed(values[0]) else { return nil }
                guard values[0] as? String == kAXApplicationDockItemSubrole else { continue }
                guard !attributeReadFailed(values[1]), !attributeReadFailed(values[2]) else { return nil }
                guard let url = values[1] as? URL, let status = values[2] as? String else { continue }
                let label = status.trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty { labels[url.standardizedFileURL.path] = label }
            }
        }
        return labels
    }

    // Batch reads can succeed while returning an AX error in place of an individual attribute.
    private static func attributeReadFailed(_ value: AnyObject) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .axError else { return false }
        var error = AXError.success
        return !AXValueGetValue(axValue, .axError, &error) || (error != .noValue && error != .attributeUnsupported)
    }
}
