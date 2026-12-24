import AppKit
import StripCore

/// A window is carried by itself or from its card. The pointer is in screen coordinates, Y up.
enum CarryEvent {
    case moved(WindowID, pointer: CGPoint)
    case released(WindowID, pointer: CGPoint)
}

/// Reports the windows of other apps that the user carries with the mouse, for as long as it exists. macOS passes mouse
/// events of other apps without a permission.
final class WindowCarryMonitor {
    private var monitor: Any?
    /// Nil until the window under the pointer is known, and when there is none.
    private var carry: WindowCarry?
    /// The press being followed. Nil while the button is up or has not moved yet.
    private var press: UUID?
    private let queue = DispatchQueue(label: "aerostrip.window-carry", qos: .userInteractive)
    private let onEvent: (CarryEvent) -> Void

    /// `onEvent` is called on the main queue.
    init(onEvent: @escaping (CarryEvent) -> Void) {
        self.onEvent = onEvent
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let pointerAX = event.cgEvent?.location else { return }
            if event.type == .leftMouseUp { self?.released() } else { self?.dragged(to: pointerAX) }
        }
    }

    deinit { monitor.map(NSEvent.removeMonitor) }

    private func dragged(to pointerAX: CGPoint) {
        guard press != nil else {
            press = UUID()
            read({ Desktop.windowsOnScreen() }) { $0.carry = WindowCarry(at: pointerAX, in: $1) }
            return
        }
        guard let window = carry?.window else { return }
        if carry?.needsCheck(at: pointerAX) == true {
            read({ Desktop.window(window) }) { monitor, entry in
                entry.map { monitor.carry?.observe($0.boundsAX, at: pointerAX) }
                monitor.reportMove()
            }
        }
        reportMove()
    }

    private func reportMove() {
        if let carry, carry.isConfirmed { onEvent(.moved(carry.window, pointer: NSEvent.mouseLocation)) }
    }

    private func released() {
        let released = carry
        (carry, press) = (nil, nil)
        if let released, released.isConfirmed { onEvent(.released(released.window, pointer: NSEvent.mouseLocation)) }
    }

    /// Reads in the background and in order. What was read for a press that has ended is dropped.
    private func read<T>(_ work: @escaping () -> T, then deliver: @escaping (WindowCarryMonitor, T) -> Void) {
        let press = press
        queue.async { [weak self] in
            let result = work()
            DispatchQueue.main.async {
                guard let self, self.press == press else { return }
                deliver(self, result)
            }
        }
    }
}
