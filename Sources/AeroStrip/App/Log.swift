import Foundation

/// Messages go to stderr. Set AEROSTRIP_DEBUG to see debug messages.
enum Log {
    private static let showsDebug = ProcessInfo.processInfo.environment["AEROSTRIP_DEBUG"] != nil

    static func debug(_ category: String, _ message: @autoclosure () -> String) {
        if showsDebug { write("debug", category, message()) }
    }
    static func info(_ category: String, _ message: String) { write("info", category, message) }
    static func warn(_ category: String, _ message: String) { write("warn", category, message) }

    private static func write(_ level: String, _ category: String, _ message: String) {
        let ms = String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))
        FileHandle.standardError.write(Data("\(ms) [\(level)] \(category): \(message)\n".utf8))
    }
}
