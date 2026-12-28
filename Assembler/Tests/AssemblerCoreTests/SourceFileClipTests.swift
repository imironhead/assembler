import XCTest
import CoreMedia
@testable import AssemblerCore

final class SourceFileClipTests: XCTestCase {

    // MARK: - SourceFile

    func testSourceFileHasUniqueIDs() {
        let url = URL(fileURLWithPath: "/fake/video.mp4")
        let sf1 = SourceFile(url: url)
        let sf2 = SourceFile(url: url)
        XCTAssertNotEqual(sf1.id, sf2.id)
    }

    func testSourceFileExplicitID() {
        let id = UUID()
        let url = URL(fileURLWithPath: "/fake/video.mp4")
        let sf = SourceFile(id: id, url: url)
        XCTAssertEqual(sf.id, id)
    }

    // MARK: - One SourceFile -> Multiple Clips

    func testOneSourceFileCanProduceMultipleClips() {
        let source = SourceFile(
            url: URL(fileURLWithPath: "/fake/video.mp4"),
            duration: CMTime(seconds: 60, preferredTimescale: 600)
        )

        let clip1 = Clip(
            source: source,
            inPoint: CMTime(seconds: 0, preferredTimescale: 600),
            outPoint: CMTime(seconds: 10, preferredTimescale: 600)
        )
        let clip2 = Clip(
            source: source,
            inPoint: CMTime(seconds: 20, preferredTimescale: 600),
            outPoint: CMTime(seconds: 35, preferredTimescale: 600)
        )
        let clip3 = Clip(
            source: source,
            inPoint: CMTime(seconds: 50, preferredTimescale: 600),
            outPoint: CMTime(seconds: 60, preferredTimescale: 600)
        )

        // All clips reference the same SourceFile
        XCTAssertEqual(clip1.source.id, source.id)
        XCTAssertEqual(clip2.source.id, source.id)
        XCTAssertEqual(clip3.source.id, source.id)

        // Each clip has a unique ID
        XCTAssertNotEqual(clip1.id, clip2.id)
        XCTAssertNotEqual(clip2.id, clip3.id)
        XCTAssertNotEqual(clip1.id, clip3.id)

        // In/out points differ across clips
        XCTAssertNotEqual(clip1.inPoint, clip2.inPoint)
        XCTAssertNotEqual(clip2.inPoint, clip3.inPoint)
    }

    func testClipDurationIsOutMinusIn() {
        let source = SourceFile(url: URL(fileURLWithPath: "/fake/video.mp4"))
        let inPt = CMTime(seconds: 5, preferredTimescale: 600)
        let outPt = CMTime(seconds: 15, preferredTimescale: 600)
        let clip = Clip(source: source, inPoint: inPt, outPoint: outPt)

        let expected = CMTime(seconds: 10, preferredTimescale: 600)
        XCTAssertEqual(clip.duration, expected)
    }

    func testClipIDIsStable() {
        let id = UUID()
        let source = SourceFile(url: URL(fileURLWithPath: "/fake/video.mp4"))
        let clip = Clip(id: id, source: source, inPoint: .zero, outPoint: CMTime(seconds: 5, preferredTimescale: 600))
        XCTAssertEqual(clip.id, id)
    }
}
