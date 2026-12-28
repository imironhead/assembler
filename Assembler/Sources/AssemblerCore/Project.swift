import Foundation
import Observation

/// The root data model for an assembler project.
/// Holds all imported source files and the main editing timeline.
@Observable
public final class Project {
    /// All imported source video files.
    public var sources: [SourceFile]
    /// The main editing timeline.
    public var timeline: Timeline

    public init(sources: [SourceFile] = [], timeline: Timeline = Timeline()) {
        self.sources = sources
        self.timeline = timeline
    }

    /// Adds a source file to the project.
    public func addSource(_ source: SourceFile) {
        sources.append(source)
    }

    /// Removes a source file by its ID.
    public func removeSource(id: UUID) {
        sources.removeAll { $0.id == id }
    }

    /// Returns true if a source file with the given URL is already in the project.
    public func containsSource(url: URL) -> Bool {
        sources.contains { $0.url == url }
    }
}
