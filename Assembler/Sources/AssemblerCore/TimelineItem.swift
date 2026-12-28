import Foundation

/// An item that can appear in the timeline: either a video clip or a static image card.
public enum TimelineItem: Sendable {
    case clip(Clip)
    case imageCard(ImageCard)
}

extension TimelineItem: Identifiable {
    public var id: UUID {
        switch self {
        case .clip(let clip): return clip.id
        case .imageCard(let card): return card.id
        }
    }
}

extension TimelineItem: Hashable {
    public static func == (lhs: TimelineItem, rhs: TimelineItem) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
