import Foundation
import CoreMedia

/// A source video file imported into the project.
public struct SourceFile: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var url: URL
    /// Duration of the source video. May be a placeholder value before actual metadata is loaded.
    public var duration: CMTime

    public init(id: UUID = UUID(), url: URL, duration: CMTime = .zero) {
        self.id = id
        self.url = url
        self.duration = duration
    }
}
