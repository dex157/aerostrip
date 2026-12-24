import CoreGraphics
import Foundation
import StripCore

/// How AeroSpace lays out a container.
enum AeroLayout: Equatable, RawRepresentable, Codable {
    enum Axis { case horizontal, vertical }

    case tiles(Axis), accordion(Axis), nativeFullScreen
    /// Floating windows and anything a newer AeroSpace may report.
    case other(String)

    init(rawValue: String) {
        self = switch rawValue {
        case "h_tiles": .tiles(.horizontal)
        case "v_tiles": .tiles(.vertical)
        case "h_accordion": .accordion(.horizontal)
        case "v_accordion": .accordion(.vertical)
        case "macos_native_fullscreen": .nativeFullScreen
        default: .other(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .tiles(.horizontal): "h_tiles"
        case .tiles(.vertical): "v_tiles"
        case .accordion(.horizontal): "h_accordion"
        case .accordion(.vertical): "v_accordion"
        case .nativeFullScreen: "macos_native_fullscreen"
        case let .other(name): name
        }
    }

    var axis: Axis? {
        switch self {
        case let .tiles(axis), let .accordion(axis): axis
        case .nativeFullScreen, .other: nil
        }
    }

    var isTiles: Bool { if case .tiles = self { true } else { false } }
    var isAccordion: Bool { if case .accordion = self { true } else { false } }
}

/// A window as AeroSpace reports it.
struct AeroWindow: Codable, Equatable {
    let id: WindowID
    let workspace: String
    let layout: AeroLayout
    let pid: ProcessID
    var rootLayout: AeroLayout?
    var appID: String?
    var appName: String?

    /// Whether AeroSpace has the window in the same place.
    func isPlaced(like other: AeroWindow) -> Bool {
        workspace == other.workspace && layout == other.layout && rootLayout == other.rootLayout
    }

    enum CodingKeys: String, CodingKey {
        case id = "window-id", workspace, layout = "window-parent-container-layout", pid = "app-pid"
        case rootLayout = "workspace-root-container-layout", appID = "app-bundle-id", appName = "app-name"
    }
}

/// A line of `aerospace subscribe`. AeroSpace may leave out any detail.
enum AeroEvent: Equatable {
    case focusedWorkspaceChanged(from: String?, to: String?)
    case focusChanged(workspace: String?, window: WindowID?)
    case windowDetected
    case bindingTriggered(mode: String?, binding: String?)

    /// The names of the events to subscribe to.
    enum Name: String, CaseIterable, Decodable {
        case focusedWorkspaceChanged = "focused-workspace-changed"
        case focusChanged = "focus-changed"
        case windowDetected = "window-detected"
        case bindingTriggered = "binding-triggered"
    }
}

extension AeroEvent: Decodable {
    private enum CodingKeys: String, CodingKey { case name = "_event", workspace, prevWorkspace, windowId, mode, binding }

    init(from decoder: Decoder) throws {
        let line = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? { try line.decodeIfPresent(String.self, forKey: key) }
        self = switch try line.decode(Name.self, forKey: .name) {
        case .focusedWorkspaceChanged: .focusedWorkspaceChanged(from: try text(.prevWorkspace), to: try text(.workspace))
        case .focusChanged:
            .focusChanged(workspace: try text(.workspace), window: try line.decodeIfPresent(WindowID.self, forKey: .windowId))
        case .windowDetected: .windowDetected
        case .bindingTriggered: .bindingTriggered(mode: try text(.mode), binding: try text(.binding))
        }
    }
}

/// AeroSpace's own default.
let defaultAccordionPadding: CGFloat = 30

/// `accordion-padding` in the text of AeroSpace's config file.
func accordionPadding(inConfig text: String) -> CGFloat {
    for line in text.split(whereSeparator: \.isNewline) {
        let pair = line.prefix { $0 != "#" }.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if pair.first?.hasPrefix("[") == true { break }
        if pair.count == 2, pair[0] == "accordion-padding", let value = Int(pair[1]) { return CGFloat(max(0, value)) }
    }
    return defaultAccordionPadding
}
