import Foundation
import CoreMedia

/// A static image card used as a chapter title or scene transition in the timeline.
public struct ImageCard: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var url: URL
    /// How long the image card is displayed during playback.
    public var duration: CMTime
    /// Duration of the fade-in effect at the start of the card, in seconds.
    public var fadeInDuration: Double
    /// Duration of the fade-out effect at the end of the card, in seconds.
    public var fadeOutDuration: Double

    public init(
        id: UUID = UUID(),
        url: URL,
        duration: CMTime = CMTime(seconds: 3, preferredTimescale: 600),
        fadeInDuration: Double = 0.5,
        fadeOutDuration: Double = 0.5
    ) {
        self.id = id
        self.url = url
        self.duration = duration
        self.fadeInDuration = fadeInDuration
        self.fadeOutDuration = fadeOutDuration
    }
}
