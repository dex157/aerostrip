import CoreGraphics

/// Adjacent tiles get separate centers. Windows that substantially overlap, including
/// the leaves of an accordion, share one row above the stack in desktop order.
package func windowIconGroups(_ frames: [CGRect]) -> [[Int]] {
    var groups: [[Int]] = []
    for i in frames.indices {
        let frame = frames[i]
        var group = [i]
        for j in groups.indices.reversed() {
            let overlaps = groups[j].contains { k in
                let other = frames[k]
                let common = frame.intersection(other)
                return common.width >= max(frame.width, other.width) / 2
                    && common.height >= max(frame.height, other.height) / 2
            }
            if overlaps { group += groups.remove(at: j) }
        }
        groups.append(group.sorted())
    }
    return groups
}
