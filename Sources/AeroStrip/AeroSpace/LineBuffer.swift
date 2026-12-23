import Foundation

/// Cuts a stream of bytes into lines.
struct LineBuffer {
    private var rest = Data()

    /// Returns the lines that `chunk` completes, and keeps what comes after them.
    mutating func append(_ chunk: Data) -> [Data] {
        var lines = (rest + chunk).split(separator: 0x0A, omittingEmptySubsequences: false).map { Data($0) }
        rest = lines.removeLast()
        return lines
    }
}
