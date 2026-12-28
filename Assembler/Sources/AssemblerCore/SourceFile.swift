import Foundation
import CoreMedia

/// Distinguishes whether a source file is a video or a static image.
public enum SourceFileKind: Sendable, Hashable {
    case video
    case image
}

/// A source file (video or image) imported into the project.
public struct SourceFile: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var url: URL
    /// Duration of the source video. Zero for image sources.
    public var duration: CMTime
    /// Whether this source is a video clip or a static image.
    public var kind: SourceFileKind

    public init(
        id: UUID = UUID(),
        url: URL,
        duration: CMTime = .zero,
        kind: SourceFileKind = .video
    ) {
        self.id = id
        self.url = url
        self.duration = duration
        self.kind = kind
    }
}
