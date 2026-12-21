import Foundation

/// A window as AeroSpace reports it.
struct AeroWindow: Decodable {
    let id: UInt32
    let workspace: String
    let app: String
    let pid: Int32
    enum CodingKeys: String, CodingKey { case id = "window-id", workspace, app = "app-name", pid = "app-pid" }
}

/// The `aerospace` command-line client.
enum Aero {
    static let executable = ["/opt/homebrew/bin/aerospace", "/usr/local/bin/aerospace"]
        .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/aerospace"

    static func run(_ args: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    static func windows() -> [AeroWindow]? {
        run(["list-windows", "--all", "--json", "--format", "%{window-id} %{workspace} %{app-name} %{app-pid}"])
            .flatMap { try? JSONDecoder().decode([AeroWindow].self, from: $0) }
    }

    static func focusedWorkspace() -> String? {
        run(["list-workspaces", "--focused"])
            .flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Every binding of every mode: mode → key notation (as in `binding-triggered`) → commands.
    static func bindings() -> [String: [String: String]] {
        guard let modes = run(["list-modes"]).flatMap({ String(data: $0, encoding: .utf8) }) else { return [:] }
        var result: [String: [String: String]] = [:]
        for mode in modes.split(whereSeparator: \.isNewline).map(String.init) where !mode.isEmpty {
            if let data = run(["config", "--get", "mode.\(mode).binding", "--json"]),
               let map = try? JSONDecoder().decode([String: String].self, from: data) {
                result[mode] = map
            }
        }
        return result
    }

    static func focus(workspace: String) {
        DispatchQueue.global().async { _ = run(["workspace", workspace]) }
    }
}

struct AeroEvent: Decodable {
    let event: String
    let workspace: String?
    let prevWorkspace: String?
    let mode: String?
    let binding: String?
    enum CodingKeys: String, CodingKey { case event = "_event", workspace, prevWorkspace, mode, binding }
}

/// Keeps `aerospace subscribe` running and delivers its JSON lines on the main queue.
final class AeroSubscription {
    private var process: Process?
    private var buffer = Data()
    private let onEvent: (AeroEvent) -> Void

    init(onEvent: @escaping (AeroEvent) -> Void) { self.onEvent = onEvent }

    func start() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Aero.executable)
        process.arguments = ["subscribe", "--no-send-initial", "focused-workspace-changed", "focus-changed", "window-detected", "binding-triggered"]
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
