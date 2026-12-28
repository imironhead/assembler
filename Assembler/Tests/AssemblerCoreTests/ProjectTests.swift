import XCTest
import CoreMedia
@testable import AssemblerCore

final class ProjectTests: XCTestCase {

    func testProjectDefaultInit() {
        let project = Project()
        XCTAssertTrue(project.sources.isEmpty)
        XCTAssertTrue(project.timeline.items.isEmpty)
    }

    func testProjectAddSource() {
        let project = Project()
        let source = SourceFile(url: URL(fileURLWithPath: "/fake/video.mp4"))
        project.addSource(source)
        XCTAssertEqual(project.sources.count, 1)
        XCTAssertEqual(project.sources[0].id, source.id)
    }

    func testProjectAddMultipleSources() {
        let project = Project()
        let source1 = SourceFile(url: URL(fileURLWithPath: "/fake/video1.mp4"))
        let source2 = SourceFile(url: URL(fileURLWithPath: "/fake/video2.mp4"))
        project.addSource(source1)
        project.addSource(source2)
        XCTAssertEqual(project.sources.count, 2)
    }

    func testProjectRemoveSource() {
        let project = Project()
        let source1 = SourceFile(url: URL(fileURLWithPath: "/fake/video1.mp4"))
        let source2 = SourceFile(url: URL(fileURLWithPath: "/fake/video2.mp4"))
        project.addSource(source1)
        project.addSource(source2)

        project.removeSource(id: source1.id)

        XCTAssertEqual(project.sources.count, 1)
        XCTAssertEqual(project.sources[0].id, source2.id)
    }

    func testProjectRemoveNonExistentSourceIsNoOp() {
        let project = Project()
        let source = SourceFile(url: URL(fileURLWithPath: "/fake/video.mp4"))
        project.addSource(source)

        project.removeSource(id: UUID()) // ID that doesn't exist

        XCTAssertEqual(project.sources.count, 1)
    }

    func testProjectHoldsTimeline() {
        let timeline = Timeline()
        let source = SourceFile(url: URL(fileURLWithPath: "/fake/video.mp4"))
        let clip = Clip(
            source: source,
            inPoint: .zero,
            outPoint: CMTime(seconds: 10, preferredTimescale: 600)
        )
        timeline.append(.clip(clip))

        let project = Project(sources: [source], timeline: timeline)
        XCTAssertEqual(project.timeline.items.count, 1)
    }
}
