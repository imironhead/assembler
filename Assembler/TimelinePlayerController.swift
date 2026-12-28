import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import CoreGraphics
import Observation
import AppKit

/// Manages continuous preview playback of all timeline items using AVMutableComposition.
/// Builds a composition with separate tracks for video clips and image cards, then
/// applies an AVVideoComposition with opacity ramps for image card fade-in/fade-out.
@Observable
final class TimelinePlayerController {
    /// The player loaded with the composed timeline. Bind this to VideoPlayerView.
    var player: AVPlayer = AVPlayer()
    /// Current playback position in seconds.
    var currentTime: Double = 0
    /// Total duration of the composed timeline in seconds.
    var totalDuration: Double = 0
    /// Whether the player is currently playing.
    var isPlaying: Bool = false

    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var buildTask: Task<Void, Never>?

    deinit {
        buildTask?.cancel()
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Playback control

    func play() {
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    /// Seeks to the beginning and pauses.
    func jumpToBeginning() {
        player.seek(to: .zero)
        currentTime = 0
        isPlaying = false
        player.pause()
    }

    // MARK: - Composition building

    /// Rebuilds the AVMutableComposition from all timeline items and loads it into the player.
    /// Image cards are rendered as static video segments with opacity fade-in/fade-out.
    func rebuild(from items: [TimelineItem]) {
        buildTask?.cancel()
        player.pause()
        isPlaying = false
        currentTime = 0
        totalDuration = 0

        guard !items.isEmpty else {
            player.replaceCurrentItem(with: nil)
            return
        }

        buildTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.buildAndLoad(items: items)
        }
    }

    // MARK: - Private

    @MainActor
    private func buildAndLoad(items: [TimelineItem]) async {
        // Step 1: determine render size from the first video clip, default 1280x720
        let renderSize = await resolveRenderSize(from: items)

        // Step 2: write temp video files for all image cards
        var imageCardAssets: [UUID: AVURLAsset] = [:]
        for item in items {
            guard !Task.isCancelled else { return }
            if case .imageCard(let card) = item {
                if let url = try? await createTempVideo(for: card, renderSize: renderSize) {
                    imageCardAssets[card.id] = AVURLAsset(url: url)
                }
            }
        }

        guard !Task.isCancelled else { return }

        // Step 3: build the AVMutableComposition with two video tracks
        let composition = AVMutableComposition()
        guard
            let clipTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: 1
            ),
            let imageTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: 2
            )
        else { return }
        let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: 3
        )

        var insertionTime = CMTime.zero
        // Collect per-item time ranges and their kind for instruction building
        struct ItemSegment {
            let range: CMTimeRange
            let item: TimelineItem
            // Preferred transform of the source video track (identity for image cards)
            let preferredTransform: CGAffineTransform
        }
        var segments: [ItemSegment] = []

        for item in items {
            guard !Task.isCancelled else { return }

            switch item {
            case .clip(let clip):
                let asset = AVURLAsset(url: clip.source.url)
                let timeRange = CMTimeRange(start: clip.inPoint, end: clip.outPoint)

                // Load the source video track's preferred transform for correct rendering
                var clipTransform: CGAffineTransform = .identity
                do {
                    let vTracks = try await asset.loadTracks(withMediaType: .video)
                    if let src = vTracks.first {
                        clipTransform = (try? await src.load(.preferredTransform)) ?? .identity
                        try clipTrack.insertTimeRange(timeRange, of: src, at: insertionTime)
                    }
                } catch {}

                do {
                    let aTracks = try await asset.loadTracks(withMediaType: .audio)
                    if let src = aTracks.first, let at = audioTrack {
                        try at.insertTimeRange(timeRange, of: src, at: insertionTime)
                    }
                } catch {}

                let seg = ItemSegment(
                    range: CMTimeRange(start: insertionTime, duration: clip.duration),
                    item: item,
                    preferredTransform: clipTransform
                )
                segments.append(seg)
                insertionTime = insertionTime + clip.duration

            case .imageCard(let card):
                if let imgAsset = imageCardAssets[card.id] {
                    let available = try? await imgAsset.load(.duration)
                    let assetDuration = available ?? card.duration
                    // Insert enough of the asset to cover the card duration
                    let insertRange = CMTimeRange(
                        start: .zero,
                        duration: min(card.duration, assetDuration)
                    )
                    do {
                        let vTracks = try await imgAsset.loadTracks(withMediaType: .video)
                        if let src = vTracks.first {
                            try imageTrack.insertTimeRange(insertRange, of: src, at: insertionTime)
                        }
                    } catch {}
                }

                let seg = ItemSegment(
                    range: CMTimeRange(start: insertionTime, duration: card.duration),
                    item: item,
                    preferredTransform: .identity
                )
                segments.append(seg)
                insertionTime = insertionTime + card.duration
            }
        }

        guard !Task.isCancelled else { return }

        // Step 4: build AVVideoComposition instructions for each segment
        let videoComposition = AVMutableVideoComposition()
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.renderSize = renderSize

        var instructions: [AVVideoCompositionInstructionProtocol] = []

        for seg in segments {
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = seg.range

            switch seg.item {
            case .clip:
                // Only reference the clip track. Referencing imageTrack when it has no
                // segments for this time range can cause the compositor to silently fail
                // and produce black frames.
                let clipLI = AVMutableVideoCompositionLayerInstruction(assetTrack: clipTrack)
                // Apply the source track's rotation/translation so the video renders correctly.
                clipLI.setTransform(seg.preferredTransform, at: seg.range.start)
                clipLI.setOpacity(1.0, at: seg.range.start)
                instruction.layerInstructions = [clipLI]

            case .imageCard(let card):
                // Only reference the image track; imageCard MP4 is already at renderSize
                // so no extra transform is needed.
                let imageLI = AVMutableVideoCompositionLayerInstruction(assetTrack: imageTrack)
                applyFadeRamps(
                    to: imageLI,
                    segmentStart: seg.range.start,
                    totalDuration: card.duration,
                    fadeIn: card.fadeInDuration,
                    fadeOut: card.fadeOutDuration
                )
                instruction.layerInstructions = [imageLI]
            }

            instructions.append(instruction)
        }

        videoComposition.instructions = instructions

        guard !Task.isCancelled else { return }

        removeObservers()
        let playerItem = AVPlayerItem(asset: composition)
        playerItem.videoComposition = videoComposition
        player.replaceCurrentItem(with: playerItem)
        totalDuration = CMTimeGetSeconds(insertionTime)
        setupObservers()

        // If the user pressed play while the composition was still being built,
        // isPlaying is true but player.play() was a no-op (no item yet).
        // Resume playback now that the item is ready.
        if isPlaying {
            player.play()
        }
    }

    /// Applies fade-in and fade-out opacity ramps to a layer instruction.
    private func applyFadeRamps(
        to instruction: AVMutableVideoCompositionLayerInstruction,
        segmentStart: CMTime,
        totalDuration: CMTime,
        fadeIn: Double,
        fadeOut: Double
    ) {
        let totalSecs = CMTimeGetSeconds(totalDuration)
        // Clamp fades so they don't overlap (each takes at most half)
        let fadIn = min(fadeIn, totalSecs * 0.5)
        let fadOut = min(fadeOut, totalSecs * 0.5)
        let scale: Int32 = 600

        if fadIn > 0 {
            // Start at opacity 0
            instruction.setOpacity(0.0, at: segmentStart)
            let fadeInEnd = segmentStart + CMTime(seconds: fadIn, preferredTimescale: scale)
            instruction.setOpacityRamp(
                fromStartOpacity: 0.0,
                toEndOpacity: 1.0,
                timeRange: CMTimeRange(start: segmentStart, end: fadeInEnd)
            )
        } else {
            instruction.setOpacity(1.0, at: segmentStart)
        }

        if fadOut > 0 {
            let segEnd = segmentStart + totalDuration
            let fadeOutStart = segEnd - CMTime(seconds: fadOut, preferredTimescale: scale)
            instruction.setOpacityRamp(
                fromStartOpacity: 1.0,
                toEndOpacity: 0.0,
                timeRange: CMTimeRange(start: fadeOutStart, end: segEnd)
            )
        }
    }

    // MARK: - Render size

    /// Returns the display size of the first video clip, or 1280x720 as default.
    private func resolveRenderSize(from items: [TimelineItem]) async -> CGSize {
        for item in items {
            if case .clip(let clip) = item {
                let asset = AVURLAsset(url: clip.source.url)
                if let vTracks = try? await asset.loadTracks(withMediaType: .video),
                   let vTrack = vTracks.first,
                   let (naturalSize, transform) = try? await vTrack.load(
                       .naturalSize, .preferredTransform
                   ) {
                    let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
                    let w = abs(rect.width)
                    let h = abs(rect.height)
                    if w > 0 && h > 0 { return CGSize(width: w, height: h) }
                }
                break
            }
        }
        return CGSize(width: 1280, height: 720)
    }

    // MARK: - Image card video generation

    /// Creates a temporary MP4 video file from an image card's static image.
    /// Writes 1-fps frames covering the full card duration.
    private func createTempVideo(for card: ImageCard, renderSize: CGSize) async throws -> URL {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("imgcard_\(card.id.uuidString)")
            .appendingPathExtension("mp4")

        // Reuse existing file if it already matches this card
        if FileManager.default.fileExists(atPath: tempURL.path) {
            return tempURL
        }

        guard let nsImage = NSImage(contentsOf: card.url) else {
            throw ImageVideoError.imageLoadFailed
        }
        guard let pixelBuffer = makePixelBuffer(from: nsImage, size: renderSize) else {
            throw ImageVideoError.pixelBufferFailed
        }

        let durationSecs = CMTimeGetSeconds(card.duration)
        // Write enough 1-fps frames to cover the full duration
        let frameCount = max(2, Int(ceil(durationSecs)) + 1)

        let writer = try AVAssetWriter(outputURL: tempURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: nil
        )

        guard writer.canAdd(input) else { throw ImageVideoError.writerSetupFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        for i in 0..<frameCount {
            guard !Task.isCancelled else {
                input.markAsFinished()
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    writer.finishWriting { c.resume() }
                }
                try? FileManager.default.removeItem(at: tempURL)
                throw ImageVideoError.cancelled
            }
            let presentationTime = CMTime(value: CMTimeValue(i), timescale: 1)
            while !input.isReadyForMoreMediaData {
                await Task.yield()
            }
            adaptor.append(pixelBuffer, withPresentationTime: presentationTime)
        }

        input.markAsFinished()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            writer.finishWriting { c.resume() }
        }

        guard writer.status == .completed else {
            throw ImageVideoError.writeFailed(writer.error)
        }

        return tempURL
    }

    /// Creates a CVPixelBuffer from an NSImage, scaled to fit the given size with black letterboxing.
    private func makePixelBuffer(from image: NSImage, size: CGSize) -> CVPixelBuffer? {
        let w = Int(size.width)
        let h = Int(size.height)

        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            nil, w, h,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        let bitmapInfo = CGBitmapInfo(rawValue:
            CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pb),
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo.rawValue
        ) else { return nil }

        // Fill black background
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return pb
        }

        // Scale image to fit within frame, preserving aspect ratio
        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let frameW = CGFloat(w)
        let frameH = CGFloat(h)
        let scale = min(frameW / imgW, frameH / imgH)
        let drawW = imgW * scale
        let drawH = imgH * scale
        let drawRect = CGRect(
            x: (frameW - drawW) / 2,
            y: (frameH - drawH) / 2,
            width: drawW,
            height: drawH
        )

        // CGContext origin is bottom-left (y increases upward); Quartz draws CGImage
        // right-side-up by placing image row 0 at rect.maxY, which maps to the top rows
        // in memory (memory_row ≈ height - quartz_y). No flip needed.
        ctx.draw(cgImage, in: drawRect)

        return pb
    }

    // MARK: - Observers

    private func setupObservers() {
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { [weak self] time in
            self?.currentTime = CMTimeGetSeconds(time)
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            self?.isPlaying = false
        }
    }

    private func removeObservers() {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
    }
}

// MARK: - Errors

private enum ImageVideoError: Error {
    case imageLoadFailed
    case pixelBufferFailed
    case writerSetupFailed
    case writeFailed(Error?)
    case cancelled
}
