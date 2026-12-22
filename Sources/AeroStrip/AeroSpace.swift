import Foundation

/// A window as AeroSpace reports it.
struct AeroWindow: Codable, Equatable {
    let id: UInt32
    let workspace: String
    let layout: String
    let pid: Int32
    var rootLayout: String?
    var isNativeFullScreen: Bool { layout == "macos_native_fullscreen" }
    enum CodingKeys: String, CodingKey {
        case id = "window-id", workspace, layout = "window-parent-container-layout", pid = "app-pid"
        case rootLayout = "workspace-root-container-layout"
    }
}

/// The `aerospace` command-line client.
enum Aero {
    /// Looked up on every use: AeroSpace can be installed or moved while AeroStrip runs.
    static var executable: String {
        ["/opt/homebrew/bin/aerospace", "/usr/local/bin/aerospace"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/aerospace"
    }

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
        run(["list-windows", "--all", "--json", "--format",
             "%{window-id} %{workspace} %{window-parent-container-layout} %{workspace-root-container-layout} %{app-pid}"])
            .flatMap { try? JSONDecoder().decode([AeroWindow].self, from: $0) }
    }

    // AeroSpace 0.22 doesn't expose accordion-padding through config --get.
    static func accordionPadding() -> CGFloat {
        guard let path = run(["config", "--config-path"]).flatMap({ String(data: $0, encoding: .utf8) }),
              let text = try? String(contentsOfFile: path.trimmingCharacters(in: .whitespacesAndNewlines), encoding: .utf8)
        else { return 30 }
        for line in text.split(whereSeparator: \.isNewline) {
            let pair = line.prefix { $0 != "#" }.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.first?.hasPrefix("[") == true { break }
            if pair.count == 2, pair[0] == "accordion-padding", let value = Int(pair[1]) { return CGFloat(max(0, value)) }
        }
        return 30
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
    let windowId: UInt32?
    let mode: String?
    let binding: String?
    enum CodingKeys: String, CodingKey { case event = "_event", workspace, prevWorkspace, windowId, mode, binding }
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
        process.arguments = ["subscribe", "focused-workspace-changed", "focus-changed", "window-detected", "binding-triggered"]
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
