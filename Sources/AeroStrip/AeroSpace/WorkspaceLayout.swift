import CoreGraphics
import StripCore

/// WindowServer reports the hiding corner for inactive workspaces. Keep the last on-screen
/// geometry, also across restarts, and guess from the layout only until the workspace has been seen.
struct WorkspaceLayout {
    /// What a restarted app needs to draw hidden workspaces as they were.
    struct Saved: Codable, Equatable {
        struct Entry: Codable, Equatable {
            let window: AeroWindow
            let frame: CGRect
            let z: Int
        }
        var entries: [Entry] = []
        var focused: [String: WindowID] = [:]
    }

    var saved: Saved {
        Saved(entries: seen.values.map { Saved.Entry(window: $0.window, frame: $0.frame, z: $0.z) }.sorted { $0.window.id < $1.window.id },
              focused: focused)
    }

    init(restoring saved: Saved = Saved()) {
        seen = Dictionary(saved.entries.map { ($0.window.id, ($0.window, $0.frame, $0.z)) }, uniquingKeysWith: { first, _ in first })
        focused = saved.focused
        unverified = Set(seen.keys)
    }

    var accordionPadding = defaultAccordionPadding
    var focused: [String: WindowID] = [:]
    private var seen: [WindowID: (window: AeroWindow, frame: CGRect, z: Int)] = [:]
    private var bounds: [WindowID: CGRect] = [:]
    /// Windows that AeroSpace has parked in a corner, where only an edge of them is on a screen.
    private var parked: Set<WindowID> = []
    /// Restored windows that may have been resized while AeroStrip was not running.
    private var unverified: Set<WindowID>

    mutating func record(_ windows: [AeroWindow], entries: [DesktopWindowEntry], current: String?, screens: [CGRect]) {
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        fillPlacesOfWindowsThatLeft(byID, current: current)
        seen = seen.filter { byID[$0.key]?.isPlaced(like: $0.value.window) == true }
        focused = focused.filter { byID[$0.value]?.workspace == $0.key }
        bounds.removeAll(keepingCapacity: true)
        parked.removeAll(keepingCapacity: true)
        for (z, entry) in entries.enumerated() {
            guard let window = byID[entry.id] else { continue }
            let frame = entry.boundsAX
            bounds[entry.id] = frame
            if unverified.remove(entry.id) != nil, let old = seen[entry.id]?.frame.size,
               abs(old.width - frame.width) > 2 || abs(old.height - frame.height) > 2 {
                seen[entry.id] = nil
            }
            guard frame.width > 1, frame.height > 1 else { continue }
            let shown = screens.reduce(CGFloat.zero) { sum, screen in
                let part = screen.intersection(frame)
                return part.isNull ? sum : sum + part.width * part.height
            } / (frame.width * frame.height)
            if shown < 0.01 { parked.insert(entry.id) }
            if window.workspace == current, shown >= 0.6 { seen[entry.id] = (window, frame, z) }
        }
    }

    /// AeroSpace gives the place of a tile that left a hidden workspace to the others only when the workspace is shown.
    private mutating func fillPlacesOfWindowsThatLeft(_ windows: [WindowID: AeroWindow], current: String?) {
        func stays(_ window: AeroWindow) -> Bool {
            windows[window.id].map { $0.workspace == window.workspace && $0.layout.axis != nil } ?? false
        }
        let hidden = seen.values.map(\.window).filter { $0.workspace != current && $0.layout.axis != nil }
        let gone = hidden.filter { !stays($0) }.sorted { $0.id < $1.id }
        var rest = hidden
        for left in gone {
            rest.removeAll { $0.id == left.id }
            guard let place = seen[left.id]?.frame else { continue }
            let frames = framesFilling(place, of: left, with: rest.filter { $0.workspace == left.workspace })
            for (id, frame) in frames { seen[id]?.frame = frame }
        }
        // The last window of a nested container moves to the one around it. That is no reason to forget where it is.
        let changed = Set(gone.map(\.workspace))
        for window in rest where changed.contains(window.workspace) { windows[window.id].map { seen[window.id]?.window = $0 } }
    }

    /// The new frames of the windows that shared a container with one that left, or of all if it was alone there.
    private func framesFilling(_ place: CGRect, of left: AeroWindow, with rest: [AeroWindow]) -> [WindowID: CGRect] {
        func siblings(_ axis: AeroLayout.Axis) -> [(id: WindowID, frame: CGRect)] {
            rest.compactMap { window in seen[window.id].map { (window.id, $0.frame) } }.filter { _, frame in
                axis == .horizontal ? frame.minY >= place.minY - 2 && frame.maxY <= place.maxY + 2
                    : frame.minX >= place.minX - 2 && frame.maxX <= place.maxX + 2
            }
        }
        guard let own = left.layout.axis else { return [:] }
        if left.layout.isAccordion {
            let ids = Set(rest.filter { $0.layout == left.layout || left.layout == left.rootLayout }.map(\.id))
            let stack = siblings(own).filter { ids.contains($0.id) }
                .sorted { own == .vertical ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
            if !stack.isEmpty || left.layout == left.rootLayout {
                let area = stack.reduce(place) { $0.union($1.frame) }
                return stackedFrames(stack.map(\.id), along: own, front: focused[left.workspace], in: area)
            }
        }
        let axis = siblings(own).isEmpty ? left.rootLayout?.axis ?? own : own, tiles = siblings(axis)
        return Dictionary(uniqueKeysWithValues: zip(tiles.map(\.id), retiled(tiles.map(\.frame), removing: place, along: axis)))
    }

    func windows(_ group: [AeroWindow], in screen: CGRect) -> [StripRenderWindow] {
        guard let key = group.first?.workspace else { return [] }
        let front = focused[key]
        let anchor = group.compactMap { seen[$0.id]?.frame }.reduce(CGRect.null) { $0.union($1) }
        let base = anchor.isNull ? screen.origin : anchor.origin
        let unseen = group.filter { seen[$0.id] == nil && $0.layout.isTiles && bounds[$0.id] != nil }
        let root = group.lazy.compactMap(\.rootLayout).first ?? unseen.first?.layout ?? .tiles(.horizontal)
        let packed = packedOrigins(unseen.map { ($0.layout, bounds[$0.id]?.size ?? .zero) }, root: root, available: screen.size)
        // Tiles opened since the workspace was last seen go after the known ones, if there is room.
        let end = root.axis == .horizontal ? CGPoint(x: anchor.maxX, y: base.y) : CGPoint(x: base.x, y: anchor.maxY)
        let start = anchor.isNull ? base : end
        let guessed = Dictionary(uniqueKeysWithValues: zip(unseen, packed).map {
            ($0.id, CGPoint(x: start.x + $1.x, y: start.y + $1.y))
        })
        // AeroSpace makes room for them only when the workspace is shown.
        let packedSize = zip(unseen, packed).reduce(CGSize.zero) { size, tile in
            let tileSize = bounds[tile.0.id]?.size ?? .zero
            return CGSize(width: max(size.width, tile.1.x + tileSize.width), height: max(size.height, tile.1.y + tileSize.height))
        }
        let placed = root.isAccordion ? stackedFrames(group, root: root, front: front, in: screen)
            : squeezedFrames(group, adding: unseen, ofSize: packedSize, along: root.axis ?? .horizontal, in: screen)
        let result: [StripRenderWindow] = group.compactMap { window in
            let saved = placed[window.id] ?? seen[window.id]?.frame
            let sizes = [bounds[window.id]?.size, seen[window.id]?.frame.size]
            guard let windowSize = sizes.lazy.compactMap({ $0 }).first(where: { $0.width > 1 && $0.height > 1 }) else { return nil }
            var point = guessed[window.id] ?? base, size = windowSize
            if saved == nil, window.layout.isAccordion {
                let stack = group.filter { $0.layout == window.layout }.map(\.id)
                size = stack.lazy.compactMap { (placed[$0] ?? seen[$0]?.frame)?.size }.first ?? size
                let inset = accordionInsets(window.id, in: stack, front: front).leading
                if window.layout.axis == .vertical { point.y += inset } else { point.x += inset }
            }
            return StripRenderWindow(id: window.id, pid: window.pid, frameAX: saved ?? CGRect(origin: point, size: size),
                                     windowSize: windowSize)
        }
        // Draw the focused window last even if WindowServer still reports the old order.
        func depth(_ window: StripRenderWindow) -> Int {
            if front == window.id { return -1 }
            return seen[window.id]?.z ?? Int.max
        }
        return result.sorted { depth($0) > depth($1) }
    }

    /// The hidden windows of a workspace that will have another size when it is shown, because windows came or left.
    /// `card` is what `windows` returned for them.
    func resizes(_ group: [AeroWindow], card: [StripRenderWindow]) -> [WindowResize] {
        let tiled = Set(group.filter { $0.layout.axis != nil }.map(\.id))
        return card.compactMap { window in
            let size = CGSize(width: window.frameAX.width.rounded(), height: window.frameAX.height.rounded())
            guard tiled.contains(window.id), parked.contains(window.id), let frame = bounds[window.id],
                  abs(frame.width - size.width) > 2 || abs(frame.height - size.height) > 2 else { return nil }
            return WindowResize(id: window.id, pid: window.pid, parkedAX: frame, size: size)
        }
    }

    /// The space for the tiles of any workspace, as far as it has been seen. Nil when nothing has.
    private func area(in screen: CGRect) -> CGRect? {
        let area = seen.values.filter { $0.window.layout.axis != nil && $0.frame.intersects(screen) }.reduce(CGRect.null) { $0.union($1.frame) }
        return area.isNull ? nil : area
    }

    /// The frames of the windows in a root accordion that windows were added to. Empty when there are none.
    private func stackedFrames(_ group: [AeroWindow], root: AeroLayout, front: WindowID?, in screen: CGRect) -> [WindowID: CGRect] {
        let members = group.filter { $0.layout == root }.map(\.id), vertical = root.axis == .vertical
        let known = members.compactMap { id in seen[id].map { (id: id, frame: $0.frame) } }
            .sorted { vertical ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
        let added = members.filter { seen[$0] == nil && bounds[$0] != nil }
        let taken = known.reduce(CGRect.null) { $0.union($1.frame) }
        guard !added.isEmpty, let area = taken.isNull ? area(in: screen) : taken else { return [:] }
        return stackedFrames(known.map(\.id) + added, along: vertical ? .vertical : .horizontal, front: front, in: area)
    }

    private func stackedFrames(_ stack: [WindowID], along axis: AeroLayout.Axis, front: WindowID?, in area: CGRect) -> [WindowID: CGRect] {
        Dictionary(stack.map { id in
            let (leading, trailing) = accordionInsets(id, in: stack, front: front)
            let frame = axis == .vertical
                ? CGRect(x: area.minX, y: area.minY + leading, width: area.width, height: area.height - leading - trailing)
                : CGRect(x: area.minX + leading, y: area.minY, width: area.width - leading - trailing, height: area.height)
            return (id, frame)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The frames of all tiles once there is room for `added`, which take `size` now. Empty when they fit in next to the known
    /// ones, which then are where they were. The only window of a workspace takes all of it.
    private func squeezedFrames(_ group: [AeroWindow], adding added: [AeroWindow], ofSize size: CGSize, along axis: AeroLayout.Axis,
                                in screen: CGRect) -> [WindowID: CGRect] {
        func along(_ size: CGSize) -> CGFloat { axis == .horizontal ? size.width : size.height }
        let known = group.filter { $0.layout.axis != nil }.compactMap { window in seen[window.id].map { (id: window.id, frame: $0.frame) } }
        let taken = known.reduce(CGRect.null) { $0.union($1.frame) }
        let fits = along(taken.isNull ? .zero : taken.size) + along(size) <= along(screen.size)
        guard !added.isEmpty, !fits || (known.isEmpty && added.count == 1) else { return [:] }
        if known.isEmpty {
            guard let area = area(in: screen) else { return [:] }
            return Dictionary(uniqueKeysWithValues: zip(added.map(\.id), retiled([area], adding: added.count - 1, along: axis)))
        }
        let frames = retiled(known.map(\.frame), adding: added.count, along: axis)
        return Dictionary(zip(known.map(\.id) + added.map(\.id), frames), uniquingKeysWith: { first, _ in first })
    }

    /// The space AeroSpace leaves before and after a window along the accordion.
    private func accordionInsets(_ id: WindowID, in stack: [WindowID], front: WindowID?) -> (leading: CGFloat, trailing: CGFloat) {
        guard let index = stack.firstIndex(of: id), stack.count > 1 else { return (0, 0) }
        if index == 0 { return (0, accordionPadding) }
        if index == stack.count - 1 { return (accordionPadding, 0) }
        let active = front.flatMap { stack.firstIndex(of: $0) } ?? stack.count - 1
        if index == active - 1 { return (0, 2 * accordionPadding) }
        if index == active + 1 { return (2 * accordionPadding, 0) }
        return (accordionPadding, accordionPadding)
    }
}

/// The frames of tiles after the one at `removed` left their container or `count` more were added at its end. The added ones
/// come last. As in AeroSpace, a new tile gets the average share, and then all shares grow or shrink by the same amount until
/// they take the space there was.
func retiled(_ frames: [CGRect], removing removed: CGRect? = nil, adding count: Int = 0, along axis: AeroLayout.Axis) -> [CGRect] {
    let horizontal = axis == .horizontal
    func span(_ frame: CGRect) -> ClosedRange<CGFloat> { horizontal ? frame.minX...frame.maxX : frame.minY...frame.maxY }
    func placed(_ frame: CGRect, at start: CGFloat, size: CGFloat) -> CGRect {
        horizontal ? CGRect(x: start, y: frame.minY, width: size, height: frame.height)
            : CGRect(x: frame.minX, y: start, width: frame.width, height: size)
    }
    let all = frames + [removed].compactMap { $0 }
    // Windows that overlap along the axis share a nested container.
    let spans = all.map(span).sorted { $0.lowerBound < $1.lowerBound }.reduce(into: [ClosedRange<CGFloat>]()) { spans, span in
        if let last = spans.last, span.lowerBound < last.upperBound {
            spans[spans.count - 1] = last.lowerBound...max(last.upperBound, span.upperBound)
        } else {
            spans.append(span)
        }
    }
    guard !frames.isEmpty, let first = spans.first, let last = spans.last else { return [] }
    let gap = spans.count > 1 ? spans[1].lowerBound - first.upperBound : 0
    // A share includes half of the gap on each side that has a neighbor.
    func margins(_ index: Int, of count: Int) -> (leading: CGFloat, trailing: CGFloat) {
        (index == 0 ? 0 : gap / 2, index == count - 1 ? 0 : gap / 2)
    }
    let shares = spans.enumerated().compactMap { index, span -> (span: ClosedRange<CGFloat>, size: CGFloat)? in
        if let removed, !frames.contains(where: { span.contains(horizontal ? $0.minX : $0.minY) }),
           span.contains(horizontal ? removed.minX : removed.minY) { return nil }
        let (leading, trailing) = margins(index, of: spans.count)
        return (span, span.upperBound - span.lowerBound + leading + trailing)
    }
    let average = shares.map(\.size).reduce(0, +) / CGFloat(shares.count)
    let sizes = shares.map(\.size) + Array(repeating: average, count: count)
    let change = (last.upperBound - first.lowerBound - sizes.reduce(0, +)) / CGFloat(sizes.count)
    var start = first.lowerBound
    let places = sizes.enumerated().map { index, size -> (start: CGFloat, size: CGFloat) in
        let (leading, trailing) = margins(index, of: sizes.count), share = max(0, size + change)
        defer { start += share }
        return (start + leading, max(0, share - leading - trailing))
    }
    let known = frames.map { frame in
        let old = span(frame), index = shares.firstIndex { $0.span.contains(old.lowerBound) && $0.span.contains(old.upperBound) } ?? 0
        let share = shares[index].span, size = places[index].size, length = max(1, share.upperBound - share.lowerBound)
        return placed(frame, at: places[index].start + (old.lowerBound - share.lowerBound) / length * size,
                      size: (old.upperBound - old.lowerBound) / length * size)
    }
    let whole = all.reduce(CGRect.null) { $0.union($1) }
    return known + places.suffix(count).map { placed(whole, at: $0.start, size: $0.size) }
}

/// Top left corners for tiles whose positions are unknown, relative to the workspace. AeroSpace reports each
/// window's size and parent layout but not the order, so equal-width windows of a nested column (or equal-height
/// ones of a nested row) are stacked while they fit in `available`, and the rest follow the root layout.
func packedOrigins(_ windows: [(layout: AeroLayout, size: CGSize)], root: AeroLayout, available: CGSize) -> [CGPoint] {
    let horizontal = root.axis == .horizontal
    let nested = AeroLayout.tiles(horizontal ? .vertical : .horizontal)
    func along(_ size: CGSize) -> CGFloat { horizontal ? size.width : size.height }
    func across(_ size: CGSize) -> CGFloat { horizontal ? size.height : size.width }
    let limit = windows.reduce(across(available)) { max($0, across($1.size)) } + 2
    var cursor: CGFloat = 0
    var stacks: [(start: CGFloat, size: CGFloat, filled: CGFloat)] = []
    return windows.map { window in
        let size = along(window.size), length = across(window.size)
        var start = cursor, offset: CGFloat = 0
        if window.layout == nested, let i = stacks.firstIndex(where: { abs($0.size - size) <= 2 && $0.filled + length <= limit }) {
            (start, offset) = (stacks[i].start, stacks[i].filled)
            stacks[i].filled += length
        } else {
            if window.layout == nested { stacks.append((start, size, length)) }
            cursor += size
        }
        return horizontal ? CGPoint(x: start, y: offset) : CGPoint(x: offset, y: start)
    }
}
