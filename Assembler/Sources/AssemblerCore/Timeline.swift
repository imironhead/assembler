import Foundation
import Observation

/// An ordered sequence of timeline items (clips and image cards).
@Observable
public final class Timeline {
    public var items: [TimelineItem]

    public init(items: [TimelineItem] = []) {
        self.items = items
    }

    /// Appends an item to the end of the timeline.
    public func append(_ item: TimelineItem) {
        items.append(item)
    }

    /// Removes the item at the given index.
    public func remove(at index: Int) {
        items.remove(at: index)
    }

    /// Removes items at the given offsets (compatible with SwiftUI List onDelete).
    public func remove(atOffsets offsets: IndexSet) {
        // Remove in reverse order to keep indices stable
        for index in offsets.sorted().reversed() {
            items.remove(at: index)
        }
    }

    /// Inserts an item at the given index.
    public func insert(_ item: TimelineItem, at index: Int) {
        items.insert(item, at: index)
    }

    /// Moves items from the given offsets to a destination index (compatible with SwiftUI List onMove).
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let sortedSource = source.sorted()
        let moved = sortedSource.map { items[$0] }

        // Remove from original positions in reverse order
        for index in sortedSource.reversed() {
            items.remove(at: index)
        }

        // Adjust destination for removed items that were before it
        let adjustedDestination = destination - sortedSource.filter { $0 < destination }.count
        items.insert(contentsOf: moved, at: adjustedDestination)
    }
}
