import Foundation
import StripCore

/// The `aerospace` command-line client.
enum Aero {
    /// Looked up on every use: AeroSpace can be installed or moved while AeroStrip runs.
    static var executable: String {
        ["/opt/homebrew/bin/aerospace", "/usr/local/bin/aerospace"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/aerospace"
    }

    private static func run(_ args: [String]) -> Data? {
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
             "%{window-id} %{workspace} %{window-parent-container-layout} %{workspace-root-container-layout} %{app-pid}"
                 + " %{app-bundle-id} %{app-name}"])
            .flatMap { try? JSONDecoder().decode([AeroWindow].self, from: $0) }
    }

    /// The text of the config file, for what AeroSpace doesn't expose through config --get. Empty if it can't be read.
    static func configText() -> String {
        text(["config", "--config-path"]).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
    }

    static func focusedWorkspace() -> String? { text(["list-workspaces", "--focused"]) }

    /// Every binding of every mode: mode → key notation (as in `binding-triggered`) → commands.
    static func bindings() -> [String: [String: String]] {
        let modes = text(["list-modes"])?.split(whereSeparator: \.isNewline).map(String.init) ?? []
        return Dictionary(modes.compactMap { mode in
            run(["config", "--get", "mode.\(mode).binding", "--json"])
                .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
                .map { (mode, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    static func focus(workspace: String) {
        DispatchQueue.global().async { _ = run(["workspace", workspace]) }
    }

    /// Returns when AeroSpace has moved the window. Without `focuses` the focus stays in the current workspace.
    static func move(_ window: WindowID, to workspace: String, focuses: Bool) {
        _ = run(["move-node-to-workspace"] + (focuses ? ["--focus-follows-window"] : []) + ["--window-id", String(window), "--", workspace])
    }

    private static func text(_ args: [String]) -> String? {
        run(args).flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}
