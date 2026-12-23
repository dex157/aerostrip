import AppKit
import ApplicationServices

/// Reads the Dock's badges every 1.5 s for as long as it exists. The labels are keyed by the path of the app.
/// Without the Accessibility permission every read fails; it starts to work as soon as the permission is given.
final class DockBadgeMonitor {
    private let timer: DispatchSourceTimer

    /// `onRead` is called on the main queue after every successful read.
    init(onRead: @escaping ([String: String]) -> Void) {
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "aerostrip.dock-badges", qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(1500), leeway: .milliseconds(150))
        timer.setEventHandler {
            guard let labels = Self.readDockLabels() else { return }
            DispatchQueue.main.async { onRead(labels) }
        }
        timer.resume()
    }

    deinit { timer.cancel() }

    /// Asks for the Accessibility permission. macOS shows its dialog every time until the permission is given.
    static func requestAccess() {
        guard !AXIsProcessTrusted() else { return }
        Log.warn("badges", "no Accessibility permission, so no Dock badges: see \"Permissions\" in the README")
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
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

private extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}
