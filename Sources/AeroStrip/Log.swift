import Foundation

/// Debug and warning messages go to stderr.
/// Set AEROSTRIP_DEBUG to see debug messages.
enum Log {
    enum Level: Int { case debug, info, warn }
    static let minimumLevel: Level = ProcessInfo.processInfo.environment["AEROSTRIP_DEBUG"] != nil ? .debug : .info
    static func debug(_ category: String, _ message: @autoclosure () -> String) { if minimumLevel == .debug { write("debug", category, message()) } }
    static func info(_ category: String, _ message: @autoclosure () -> String) { write("info", category, message()) }
    static func warn(_ category: String, _ message: @autoclosure () -> String) { write("warn", category, message()) }
    private static func write(_ level: String, _ category: String, _ message: String) {
        let ms = String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))
        FileHandle.standardError.write(Data("\(ms) [\(level)] \(category): \(message)\n".utf8))
    }
}
