import XCTest
import CoreMedia
@testable import AssemblerCore

final class TimelineTests: XCTestCase {

    private var source: SourceFile!

    override func setUp() {
        super.setUp()
        source = SourceFile(
            url: URL(fileURLWithPath: "/fake/video.mp4"),
            duration: CMTime(seconds: 120, preferredTimescale: 600)
        )
    }

    // MARK: - Helpers

    private func makeClip(start: Double, end: Double) -> Clip {
        Clip(
            source: source,
            inPoint: CMTime(seconds: start, preferredTimescale: 600),
            outPoint: CMTime(seconds: end, preferredTimescale: 600)
        )
    }

    private func makeImageCard(
        fadeInDuration: Double = 0.5,
        fadeOutDuration: Double = 0.5
    ) -> ImageCard {
        ImageCard(
            url: URL(fileURLWithPath: "/fake/chapter.jpg"),
            fadeInDuration: fadeInDuration,
            fadeOutDuration: fadeOutDuration
        )
    }

    // MARK: - ImageCard fade fields

    func testImageCardDefaultFadeDurations() {
        let card = ImageCard(url: URL(fileURLWithPath: "/fake/chapter.jpg"))
        XCTAssertEqual(card.fadeInDuration, 0.5, accuracy: 0.001)
        XCTAssertEqual(card.fadeOutDuration, 0.5, accuracy: 0.001)
    }

    func testImageCardCustomFadeDurations() {
        let card = makeImageCard(fadeInDuration: 1.0, fadeOutDuration: 2.0)
        XCTAssertEqual(card.fadeInDuration, 1.0, accuracy: 0.001)
        XCTAssertEqual(card.fadeOutDuration, 2.0, accuracy: 0.001)
    }

    func testImageCardZeroFadeDurations() {
        let card = makeImageCard(fadeInDuration: 0.0, fadeOutDuration: 0.0)
        XCTAssertEqual(card.fadeInDuration, 0.0, accuracy: 0.001)
        XCTAssertEqual(card.fadeOutDuration, 0.0, accuracy: 0.001)
    }

    // MARK: - Append

    func testAppendClipAddsToTimeline() {
        let timeline = Timeline()
        let clip = makeClip(start: 0, end: 10)
        timeline.append(.clip(clip))
        XCTAssertEqual(timeline.items.count, 1)
    }

    func testAppendMultipleItems() {
        let timeline = Timeline()
        timeline.append(.clip(makeClip(start: 0, end: 10)))
        timeline.append(.imageCard(makeImageCard()))
        timeline.append(.clip(makeClip(start: 20, end: 30)))
        XCTAssertEqual(timeline.items.count, 3)
    }

    func testAppendedClipPreservesID() {
        let timeline = Timeline()
        let clip = makeClip(start: 0, end: 10)
        let originalID = clip.id
        timeline.append(.clip(clip))
        if case .clip(let stored) = timeline.items[0] {
            XCTAssertEqual(stored.id, originalID)
        } else {
            XCTFail("Expected clip at index 0")
        }
    }

    // MARK: - Remove at index

    func testRemoveAtIndex() {
        let timeline = Timeline()
        let clip1 = makeClip(start: 0, end: 5)
        let clip2 = makeClip(start: 10, end: 15)
        timeline.append(.clip(clip1))
        timeline.append(.clip(clip2))

        timeline.remove(at: 0)

        XCTAssertEqual(timeline.items.count, 1)
        if case .clip(let remaining) = timeline.items[0] {
            XCTAssertEqual(remaining.id, clip2.id)
        } else {
            XCTFail("Expected clip2 to remain")
        }
    }

    func testRemoveLastItem() {
        let timeline = Timeline()
        timeline.append(.clip(makeClip(start: 0, end: 5)))
        timeline.remove(at: 0)
        XCTAssertTrue(timeline.items.isEmpty)
    }

    // MARK: - Remove at offsets

    func testRemoveAtOffsets() {
        let timeline = Timeline()
        let clip1 = makeClip(start: 0, end: 5)
        let clip2 = makeClip(start: 10, end: 15)
        let clip3 = makeClip(start: 20, end: 25)
        timeline.append(.clip(clip1))
        timeline.append(.clip(clip2))
        timeline.append(.clip(clip3))

        timeline.remove(atOffsets: IndexSet([0, 2]))

        XCTAssertEqual(timeline.items.count, 1)
        if case .clip(let remaining) = timeline.items[0] {
            XCTAssertEqual(remaining.id, clip2.id)
        } else {
            XCTFail("Expected clip2 to remain")
        }
    }

    // MARK: - Move (reorder)

    func testMoveItemToFront() {
        let timeline = Timeline()
        let clip1 = makeClip(start: 0, end: 5)
        let clip2 = makeClip(start: 10, end: 15)
        let clip3 = makeClip(start: 20, end: 25)
        timeline.append(.clip(clip1))
        timeline.append(.clip(clip2))
        timeline.append(.clip(clip3))

        timeline.move(fromOffsets: IndexSet([2]), toOffset: 0)

        XCTAssertEqual(timeline.items.count, 3)
        XCTAssertEqual(timeline.items[0].id, clip3.id)
        XCTAssertEqual(timeline.items[1].id, clip1.id)
        XCTAssertEqual(timeline.items[2].id, clip2.id)
    }

    func testMoveItemToBack() {
        let timeline = Timeline()
        let clip1 = makeClip(start: 0, end: 5)
        let clip2 = makeClip(start: 10, end: 15)
        let clip3 = makeClip(start: 20, end: 25)
        timeline.append(.clip(clip1))
        timeline.append(.clip(clip2))
        timeline.append(.clip(clip3))

        timeline.move(fromOffsets: IndexSet([0]), toOffset: 3)

        XCTAssertEqual(timeline.items.count, 3)
        XCTAssertEqual(timeline.items[0].id, clip2.id)
        XCTAssertEqual(timeline.items[1].id, clip3.id)
        XCTAssertEqual(timeline.items[2].id, clip1.id)
    }

    func testMoveAdjacentItems() {
        let timeline = Timeline()
        let clip1 = makeClip(start: 0, end: 5)
        let clip2 = makeClip(start: 10, end: 15)
        timeline.append(.clip(clip1))
        timeline.append(.clip(clip2))

        timeline.move(fromOffsets: IndexSet([1]), toOffset: 0)

        XCTAssertEqual(timeline.items[0].id, clip2.id)
        XCTAssertEqual(timeline.items[1].id, clip1.id)
    }

    // MARK: - Init with items

    func testInitWithItems() {
        let clip = makeClip(start: 0, end: 10)
        let card = makeImageCard()
        let timeline = Timeline(items: [.clip(clip), .imageCard(card)])
        XCTAssertEqual(timeline.items.count, 2)
    }

    // MARK: - Mixed item types

    func testTimelineSupportsClipsAndImageCards() {
        let timeline = Timeline()
        let clip = makeClip(start: 0, end: 10)
        let card = makeImageCard()
        timeline.append(.clip(clip))
        timeline.append(.imageCard(card))

        if case .clip(_) = timeline.items[0] { } else {
            XCTFail("Expected clip at index 0")
        }
        if case .imageCard(_) = timeline.items[1] { } else {
            XCTFail("Expected imageCard at index 1")
        }
    }
}
