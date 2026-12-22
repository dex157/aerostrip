import Foundation

/// Keeps `aerospace subscribe` running and delivers its JSON lines on the main queue.
final class AeroSubscription {
    private var process: Process?
    private var buffer = Data()
    private let onEvent: (AeroEvent) -> Void

    init(onEvent: @escaping (AeroEvent) -> Void) {
        self.onEvent = onEvent
        start()
    }

    deinit {
        process?.terminationHandler = nil
        process?.terminate()
    }

    private func start() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Aero.executable)
        process.arguments = ["subscribe"] + AeroEvent.Name.allCases.map(\.rawValue)
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            DispatchQueue.main.async { self?.consume(chunk) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.start() }
        }
        do { try process.run() } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
            return
        }
        self.process = process
    }

    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let event = try? JSONDecoder().decode(AeroEvent.self, from: line) { onEvent(event) }
        }
    }
}
