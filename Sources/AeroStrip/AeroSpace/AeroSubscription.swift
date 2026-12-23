import Foundation

/// Keeps `aerospace subscribe` running and delivers its JSON lines on the main queue.
final class AeroSubscription {
    private var process: Process?
    private var lines = LineBuffer()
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
        // A line cut off when the last process ended must not run into the first one of the next.
        lines = LineBuffer()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Aero.executable)
        process.arguments = ["subscribe"] + AeroEvent.Name.allCases.map(\.rawValue)
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            // At the end of the stream the handler would be called over and over.
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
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
        for line in lines.append(chunk) {
            if let event = try? JSONDecoder().decode(AeroEvent.self, from: line) { onEvent(event) }
        }
    }
}
