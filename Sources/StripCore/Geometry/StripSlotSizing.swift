import CoreGraphics

/// How large the card of each rank is. `.ranked` shrinks cards with their rank, `.reversed` shrinks them toward
/// rank 0 of a strip with `count` cards, `.uniform` keeps every card full size.
enum StripSlotSizing: Equatable, Sendable {
    case ranked, reversed(count: Int), uniform

    static let minimumScale: CGFloat = 0.47
    static let minimumDecorationScale: CGFloat = 0.70

    init(_ metrics: StripMetrics, count: Int) {
        // Rank 0 is at the bottom of a column pinned to the top.
        self = switch (metrics.shrink, metrics.alignment == .top) {
        case (.off, _): .uniform
        case (.down, false), (.up, true): .ranked
        case (.down, true), (.up, false): .reversed(count: count)
        }
    }

    /// Later cards approach a readable minimum without a sudden step to equal sizes.
    func scale(at index: Int) -> CGFloat {
        func ranked(_ rank: Int) -> CGFloat {
            Self.minimumScale + (1 - Self.minimumScale) * pow(0.87, CGFloat(max(0, rank)))
        }
        return switch self {
        case .ranked: ranked(index)
        case let .reversed(count): ranked(count - 1 - index)
        case .uniform: 1
        }
    }

    /// Icons and stage labels shrink with their card, retaining at least 70% of their usual size.
    static func decorationScale(forCardScale scale: CGFloat) -> CGFloat {
        1 - (1 - minimumDecorationScale) * (1 - scale) / (1 - minimumScale)
    }

    /// How many cards fit in a panel of this height.
    static func capacity(height: CGFloat, metrics: StripMetrics) -> Int {
        let pitch = metrics.slotPitch
        guard height.isFinite, pitch.isFinite, pitch > 0 else { return 1 }
        // Keep room above the column for a card that drops in.
        let budget = height - max(0, 200 - pitch)
        // The capacity is the same whichever end the cards shrink toward.
        let sizing: Self = metrics.shrink == .off ? .uniform : .ranked
        var used = pitch * sizing.scale(at: 0)
        var count = 0
        while used <= budget {
            count += 1
            used += pitch * sizing.scale(at: count)
        }
        return max(1, count)
    }
}
