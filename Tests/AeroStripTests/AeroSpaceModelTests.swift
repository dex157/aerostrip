import Foundation
import Testing
@testable import AeroStrip

struct AeroSpaceModelTests {
    private func event(_ json: String) throws -> AeroEvent { try JSONDecoder().decode(AeroEvent.self, from: Data(json.utf8)) }

    @Test func eventsCarryTheirDetails() throws {
        #expect(try event(#"{"_event":"focus-changed","windowId":2,"workspace":"A"}"#) == .focusChanged(workspace: "A", window: 2))
        #expect(try event(#"{"_event":"focused-workspace-changed","prevWorkspace":"A","workspace":"B"}"#)
            == .focusedWorkspaceChanged(from: "A", to: "B"))
        #expect(try event(#"{"_event":"binding-triggered","mode":"main","binding":"alt-b"}"#)
            == .bindingTriggered(mode: "main", binding: "alt-b"))
        #expect(try event(#"{"_event":"window-detected","windowId":2}"#) == .windowDetected)
        #expect(throws: DecodingError.self) { try event(#"{"_event":"mode-changed"}"#) }
    }

    @Test func linesAreCutWhereverTheChunksEnd() {
        var buffer = LineBuffer()
        let chunks = ["{1", "}\n{2}\n{", "3}", "\n", "{4"].map { buffer.append(Data($0.utf8)).map { String(decoding: $0, as: UTF8.self) } }
        #expect(chunks == [[], ["{1}", "{2}"], [], ["{3}"], []])
    }

    /// The names are also in the cache on disk.
    @Test(arguments: ["h_tiles", "v_tiles", "h_accordion", "v_accordion", "macos_native_fullscreen", "floating"])
    func layoutsKeepTheirAeroSpaceNames(name: String) throws {
        let json = #"[{"window-id":1,"workspace":"A","window-parent-container-layout":"\#(name)","app-pid":3}]"#
        let windows = try JSONDecoder().decode([AeroWindow].self, from: Data(json.utf8))
        #expect(windows == [AeroWindow(id: 1, workspace: "A", layout: AeroLayout(rawValue: name), pid: 3)])
        #expect(String(decoding: try JSONEncoder().encode(windows), as: UTF8.self).contains("\"\(name)\""))
    }

    @Test func accordionPaddingComesFromTheTopLevelOfTheConfig() {
        #expect(accordionPadding(inConfig: "a = 1\naccordion-padding = 50 # wide\n[gaps]\naccordion-padding = 7") == 50)
        #expect(accordionPadding(inConfig: "[gaps]\naccordion-padding = 7") == 30)
        #expect(accordionPadding(inConfig: "") == 30)
    }
}
