import Foundation
import CoreMedia

/// A clip derived from a SourceFile, defined by in/out points relative to the source.
/// Multiple Clips can reference the same SourceFile with different in/out ranges.
public struct Clip: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// The source video file this clip is cut from.
    public var source: SourceFile
    /// Start point relative to the source file.
    public var inPoint: CMTime
    /// End point relative to the source file.
    public var outPoint: CMTime

    /// Computed duration of the clip.
    public var duration: CMTime {
        outPoint - inPoint
    }

    public init(id: UUID = UUID(), source: SourceFile, inPoint: CMTime, outPoint: CMTime) {
        self.id = id
        self.source = source
        self.inPoint = inPoint
        self.outPoint = outPoint
    }
}
