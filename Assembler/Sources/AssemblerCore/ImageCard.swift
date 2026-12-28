import Foundation
import CoreMedia

/// A static image card used as a chapter title or scene transition in the timeline.
public struct ImageCard: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var url: URL
    /// How long the image card is displayed during playback.
    public var duration: CMTime

    public init(
        id: UUID = UUID(),
        url: URL,
        duration: CMTime = CMTime(seconds: 3, preferredTimescale: 600)
    ) {
        self.id = id
        self.url = url
        self.duration = duration
    }
}
