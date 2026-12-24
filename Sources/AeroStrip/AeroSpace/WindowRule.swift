import Foundation

/// An `on-window-detected` entry of AeroSpace's config: where the windows of an app belong.
struct WindowRule: Equatable {
    var appID: String?
    /// A regular expression to find in the name of the app.
    var appName: String?
    /// Nil if the rule does something else with the window.
    var workspace: String?
    /// The rules after this one apply too.
    var continues = false

    func matches(_ window: AeroWindow) -> Bool {
        if let appID, appID != window.appID { return false }
        guard let appName else { return true }
        return window.appName?.range(of: appName, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

extension [WindowRule] {
    /// Where AeroSpace would put the window if it was opened now.
    func workspace(for window: AeroWindow) -> String? {
        let matching = filter { $0.matches(window) }
        let count = matching.firstIndex { !$0.continues }.map { $0 + 1 } ?? matching.count
        return matching.prefix(count).compactMap(\.workspace).last
    }
}

/// The rules in the text of AeroSpace's config file. AeroSpace 0.22 doesn't expose them through config --get. Those that ask for
/// more than the app, such as the title of the window, are left out.
func windowRules(inConfig text: String) -> [WindowRule] {
    var entries: [[(key: String, value: String)]] = []
    /// What to put before the keys, or nil outside of the entries.
    var prefix: String?
    for raw in text.split(whereSeparator: \.isNewline) {
        let line = strippingComment(raw).trimmingCharacters(in: .whitespaces)
        if prefix != nil, let last = entries.last?.last, last.value.hasPrefix("["), !last.value.hasSuffix("]") {
            entries[entries.count - 1][entries[entries.count - 1].count - 1].value += " " + line
        } else if line == "[[on-window-detected]]" {
            prefix = ""
            entries.append([])
        } else if line.hasPrefix("[") {
            prefix = line == "[on-window-detected.if]" && !entries.isEmpty ? "if." : nil
        } else if let prefix {
            let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2 { entries[entries.count - 1].append((prefix + pair[0], pair[1])) }
        }
    }
    return entries.compactMap(WindowRule.init)
}

private extension WindowRule {
    init?(_ entry: [(key: String, value: String)]) {
        for (key, value) in entry {
            switch key {
            case "if.app-id": appID = strings(in: value).first
            case "if.app-name-regex-substring": appName = strings(in: value).first
            // AeroSpace is running by now.
            case "if.during-aerospace-startup" where value == "false": break
            case "check-further-callbacks": continues = value == "true"
            case "run": workspace = strings(in: value).compactMap(Self.workspace(movedToBy:)).last
            default: return nil
            }
        }
        if appID == nil, appName == nil { return nil }
    }

    static func workspace(movedToBy command: String) -> String? {
        let parts = command.split(separator: " ")
        guard parts.first == "move-node-to-workspace" else { return nil }
        let names = parts.dropFirst().filter { !$0.hasPrefix("-") }
        return names.count == 1 && !["next", "prev"].contains(names[0]) ? String(names[0]) : nil
    }
}

private func strippingComment(_ line: Substring) -> String {
    var quote: Character?
    return String(line.prefix { character in
        if quote == nil, character == "'" || character == "\"" { quote = character } else if quote == character { quote = nil }
        return quote != nil || character != "#"
    })
}

/// The quoted texts of a TOML string or an array of them.
private func strings(in value: String) -> [String] {
    var found: [String] = [], rest = value[...]
    while let start = rest.firstIndex(where: { $0 == "'" || $0 == "\"" }) {
        let quote = rest[start], content = rest[rest.index(after: start)...]
        guard let end = content.firstIndex(of: quote) else { break }
        let text = String(content[..<end])
        found.append(quote == "\"" ? text.replacingOccurrences(of: "\\\\", with: "\\") : text)
        rest = content[content.index(after: end)...]
    }
    return found
}
