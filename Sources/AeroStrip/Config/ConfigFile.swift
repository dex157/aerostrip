import Foundation

/// `~/.config/aerostrip/aerostrip.toml` (or `$XDG_CONFIG_HOME/aerostrip/aerostrip.toml`).
struct ConfigFile {
    let url: URL

    static var standard: ConfigFile {
        let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return ConfigFile(url: base.appendingPathComponent("aerostrip/aerostrip.toml"))
    }

    /// Reads the file, creating it with the defaults if it is missing. Unknown keys and bad values are
    /// reported and ignored.
    func load() -> AeroStripConfig {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? AeroStripConfig.defaultText.write(to: url, atomically: true, encoding: .utf8)
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return AeroStripConfig() }
        let (config, warnings) = AeroStripConfig.parse(text)
        for warning in warnings { Log.warn("config", "\(url.path):\(warning.line): \(warning.message)") }
        return config
    }
}
