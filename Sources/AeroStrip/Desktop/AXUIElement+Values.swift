import ApplicationServices

extension AXUIElement {
    /// Nil when the element does not have the attribute or the read fails.
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    /// The frame of a window.
    var frameAX: CGRect? {
        var frame = CGRect.zero
        guard let origin = axValue(kAXPositionAttribute), AXValueGetValue(origin, .cgPoint, &frame.origin),
              let size = axValue(kAXSizeAttribute), AXValueGetValue(size, .cgSize, &frame.size) else { return nil }
        return frame
    }

    private func axValue(_ attribute: String) -> AXValue? {
        guard let value = value(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }
}
