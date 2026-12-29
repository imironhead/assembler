import Foundation
import AVFoundation
import CoreMedia

// MARK: - Errors

enum ExportError: LocalizedError {
    case ffmpegNotFound
    case noClipsInTimeline
    case clipExtractionFailed(index: Int, stderr: String)
    case imageCardRenderFailed(index: Int, stderr: String)
    case concatFailed(stderr: String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "FFmpeg binary not found in app bundle"
        case .noClipsInTimeline:
            return "No video clips found in timeline"
        case .clipExtractionFailed(let index, let stderr):
            return "Clip \(index + 1) extraction failed: \(stderr)"
        case .imageCardRenderFailed(let index, let stderr):
            return "Image card \(index + 1) render failed: \(stderr)"
        case .concatFailed(let stderr):
            return "Concatenation failed: \(stderr)"
        case .cancelled:
            return "Export was cancelled"
        }
    }
}

// MARK: - VideoInfo

/// Basic video parameters read from the first Clip.
/// Used to match image card segments to the clip format.
private struct VideoInfo {
    let width: Int
    let height: Int
    let fps: Double
    /// The video codec used by the source clips (e.g. "h264", "hevc").
    /// Image card segments must be encoded with the same codec so that
    /// concat -c copy produces a valid, single-codec output stream.
    let codecName: String
}

// MARK: - FFmpegExporter

/// Performs video export via the bundled FFmpeg binary.
///
/// Export steps:
/// 1. Detect output resolution and frame rate from the first Clip using AVFoundation.
/// 2. Pre-extract every timeline item to an MPEG-TS segment file:
///    - Clip: `ffmpeg -ss <in> -i clip.mp4 -t <dur> -c copy [-an] -f mpegts clip_N.ts`
///    - ImageCard: encode static image with `libx264/libx265 -an -f mpegts imagecard_N.ts`
/// 3. Concatenate all `.ts` segments:
///    - Clips only: concat demuxer with `-c copy` (fast, lossless).
///    - Mixed (clips + image cards): concat *video filter* with re-encoding.
///      The concat demuxer cannot be used here because it initialises its
///      decoder from the first segment's VPS/SPS/PPS and does not propagate
///      parameter-set changes from later segments.  The camera hardware encoder
///      and the software encoder (libx264/libx265) produce
///      incompatible parameter sets, so the decoder outputs black frames for
///      image-card segments.  The concat filter avoids this by independently
///      decoding each input before concatenating the frames.
///
/// Using MPEG-TS as the intermediate format eliminates two problems:
/// • Stutter at clip joins: inpoint/outpoint in the concat demuxer causes GOP
///   discontinuity; pre-extracted TS files have clean keyframe-aligned timestamps.
/// • Image-card duration/playback: MP4 container with mixed stream layouts (v+a vs
///   v-only) confuses the concat demuxer; MPEG-TS is far more robust here.
@Observable
final class FFmpegExporter: @unchecked Sendable {

    // MARK: - Observable state

    /// Current export progress (0.0 – 1.0). Meaningful only while `isRunning`.
    var progress: Double = 0
    /// Human-readable status message for display in the progress UI.
    var statusMessage: String = ""
    /// True while an export is in progress.
    var isRunning: Bool = false

    // MARK: - Private

    private var currentProcess: Process?
    private var isCancelled = false

    // MARK: - Public API

    /// Start exporting. `completion` is called on the main thread when done.
    func export(
        items: [TimelineItem],
        to outputURL: URL,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard !isRunning else { return }
        isCancelled = false
        isRunning = true
        progress = 0
        statusMessage = "Preparing…"

        Task.detached { [weak self] in
            guard let self else { return }
            do {
                try await self.performExport(items: items, to: outputURL)
                await MainActor.run {
                    self.isRunning = false
                    completion(.success(outputURL))
                }
            } catch {
                await MainActor.run {
                    self.isRunning = false
                    completion(.failure(error))
                }
            }
        }
    }

    /// Cancel any in-progress export.
    func cancel() {
        isCancelled = true
        currentProcess?.terminate()
    }

    // MARK: - Export pipeline

    private func performExport(items: [TimelineItem], to outputURL: URL) async throws {
        // The output resolution is determined by the first Clip in the timeline.
        guard let firstClip = items.compactMap({
            if case .clip(let c) = $0 { return c } else { return nil }
        }).first else {
            throw ExportError.noClipsInTimeline
        }

        let ffmpegPath = try resolveFFmpegPath()
        let videoInfo = try await detectVideoInfo(from: firstClip)

        // When image cards are present the stream layout is video-only;
        // drop audio from clips too so all entries are uniform.
        let hasImageCards = items.contains {
            if case .imageCard = $0 { return true } else { return false }
        }

        // Progress: one step per segment (clip or image card), then one for the concat pass.
        let total = Double(items.count + 1)

        // Temp directory for MPEG-TS segment files and the concat list.
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("assembler_export_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // --- Pass 1: pre-extract all timeline items to MPEG-TS segments ---
        //
        // Using MPEG-TS as the intermediate format solves two problems:
        //   • Clip stutter: inpoint/outpoint causes GOP discontinuity at joins; pre-extracting
        //     each clip to its own .ts with clean timestamps eliminates the need to
        //     decode-and-discard across the join, so playback is smooth.
        //   • Image card duration: the concat demuxer is unreliable when receiving mixed
        //     stream layouts (clip v+a vs. image card v-only); MPEG-TS handles stream-layout
        //     differences far more robustly than MP4 containers.
        var segmentURLs: [Int: URL] = [:]   // keyed by item index
        var clipCount = 0
        var imageCardCount = 0

        for (index, item) in items.enumerated() {
            if isCancelled { throw ExportError.cancelled }

            switch item {
            case .clip(let clip):
                let segURL = tmpDir.appendingPathComponent("clip_\(index).ts")
                await MainActor.run {
                    self.progress = Double(index) / total
                    self.statusMessage = "Extracting clip \(clipCount + 1)…"
                }
                try await extractClipSegment(
                    ffmpegPath: ffmpegPath,
                    clip: clip,
                    outputURL: segURL,
                    segmentIndex: index,
                    stripAudio: hasImageCards
                )
                segmentURLs[index] = segURL
                clipCount += 1

            case .imageCard(let card):
                let segURL = tmpDir.appendingPathComponent("imagecard_\(index).ts")
                await MainActor.run {
                    self.progress = Double(index) / total
                    self.statusMessage = "Rendering image card \(imageCardCount + 1)…"
                }
                try await createImageCardSegment(
                    ffmpegPath: ffmpegPath,
                    imageCard: card,
                    outputURL: segURL,
                    videoInfo: videoInfo,
                    segmentIndex: index
                )
                segmentURLs[index] = segURL
                imageCardCount += 1
            }
        }

        if isCancelled { throw ExportError.cancelled }

        // --- Pass 2: concatenate segments ---
        await MainActor.run {
            self.progress = Double(items.count) / total
            self.statusMessage = "Concatenating…"
        }

        // Build ordered list of segment URLs.
        var orderedSegments: [URL] = []
        for index in 0 ..< items.count {
            if let segURL = segmentURLs[index] {
                orderedSegments.append(segURL)
            }
        }

        if hasImageCards {
            // Mixed content: use the concat VIDEO FILTER, which independently
            // decodes each input and concatenates decoded frames.  The concat
            // demuxer fails here because it initialises the decoder from the
            // first segment's VPS/SPS/PPS and does not propagate parameter-set
            // changes from later segments; the camera hardware encoder and
            // software encoder (libx264/libx265) produce incompatible parameter
            // sets, so the decoder outputs black frames for any segment whose
            // parameters differ from the first.
            try await runConcatFilter(
                ffmpegPath: ffmpegPath,
                segmentURLs: orderedSegments,
                outputURL: outputURL,
                videoInfo: videoInfo
            )
        } else {
            // Clips only: the concat demuxer with stream copy is fast and
            // lossless since all segments share the same encoder parameters.
            var listLines: [String] = []
            for segURL in orderedSegments {
                listLines.append("file '\(segURL.path)'")
            }
            let listContent = listLines.joined(separator: "\n")
            let listURL = tmpDir.appendingPathComponent("concat.txt")
            try listContent.write(to: listURL, atomically: true, encoding: .utf8)

            try await runConcatDemuxer(
                ffmpegPath: ffmpegPath,
                listURL: listURL,
                outputURL: outputURL,
                videoInfo: videoInfo
            )
        }

        await MainActor.run {
            self.progress = 1.0
            self.statusMessage = "Done"
        }
    }

    // MARK: - Resolution detection

    /// Read video dimensions and frame rate from a clip's source file using AVFoundation.
    private func detectVideoInfo(from clip: Clip) async throws -> VideoInfo {
        let asset = AVURLAsset(url: clip.source.url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else {
            throw ExportError.noClipsInTimeline
        }

        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let nominalFrameRate = try await track.load(.nominalFrameRate)
        let formatDescriptions = try await track.load(.formatDescriptions)

        // Apply the preferred transform to get display-oriented dimensions.
        // Use CGRectApplyAffineTransform (bounding-box of the rotated rect) rather than
        // CGSize.applying(_:), because CGSize.applying includes the translation components
        // (tx, ty) of the affine transform.  When a camera embeds a non-zero translation
        // (e.g. Insta360 HEVC files), CGSize.applying returns incorrect dimensions, which
        // causes image-card segments to be encoded at the wrong size.
        let displayRect = CGRectApplyAffineTransform(CGRect(origin: .zero, size: naturalSize), transform)
        var width = Int(displayRect.width.rounded())
        var height = Int(displayRect.height.rounded())

        // Fall back to natural size if the transform produced zero dimensions.
        if width == 0 { width = Int(naturalSize.width) }
        if height == 0 { height = Int(naturalSize.height) }

        // Most H.264/H.265 encoders require even dimensions.
        if width % 2 != 0 { width += 1 }
        if height % 2 != 0 { height += 1 }

        let fps = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0

        // Detect codec from the track's format descriptions.
        // Cameras typically record in HEVC (H.265); older devices use H.264.
        var codecName = "h264"
        if let desc = formatDescriptions.first {
            let fourCC = CMFormatDescriptionGetMediaSubType(desc)
            if fourCC == kCMVideoCodecType_HEVC {
                codecName = "hevc"
            }
        }

        return VideoInfo(width: width, height: height, fps: fps, codecName: codecName)
    }

    // MARK: - Clip segment extraction

    /// Extract a clip's in/out range to an MPEG-TS segment file using stream copy.
    ///
    /// Using MPEG-TS (instead of inpoint/outpoint in the concat demuxer) gives each
    /// segment clean, independent timestamps at a keyframe boundary.  When the segments
    /// are later concatenated the join is always at a keyframe, which eliminates the
    /// decode-and-discard stutter that the inpoint/outpoint approach produces.
    private func extractClipSegment(
        ffmpegPath: String,
        clip: Clip,
        outputURL: URL,
        segmentIndex: Int,
        stripAudio: Bool
    ) async throws {
        let inSec  = CMTimeGetSeconds(clip.inPoint)
        let duration = CMTimeGetSeconds(clip.outPoint) - inSec

        var args: [String] = [
            "-y",
            "-ss",  String(format: "%.6f", inSec),
            "-i",   clip.source.url.path,
            "-t",   String(format: "%.6f", duration),
            "-c",   "copy",
        ]
        // Drop audio early so every segment has the same stream layout
        // (video-only), which the concat step requires for correct output.
        if stripAudio { args.append("-an") }
        args += ["-f", "mpegts", outputURL.path]

        let (exitCode, stderr) = try await runProcess(path: ffmpegPath, arguments: args)
        guard exitCode == 0 else {
            throw ExportError.clipExtractionFailed(index: segmentIndex, stderr: stderr)
        }
    }

    // MARK: - Image card rendering

    /// Render a static image to a video segment that matches the clip's dimensions and frame rate.
    ///
    /// The image is scaled to fill the frame (keeping aspect ratio), padded with black bars,
    /// and fade-in / fade-out effects are applied via the FFmpeg `fade` filter.
    private func createImageCardSegment(
        ffmpegPath: String,
        imageCard: ImageCard,
        outputURL: URL,
        videoInfo: VideoInfo,
        segmentIndex: Int
    ) async throws {
        let duration = CMTimeGetSeconds(imageCard.duration)
        let fadeIn = imageCard.fadeInDuration
        let fadeOut = imageCard.fadeOutDuration
        let fadeOutStart = max(0.0, duration - fadeOut)

        let w = videoInfo.width
        let h = videoInfo.height

        // Build the video filter chain:
        //   1. scale to target size keeping aspect ratio
        //   2. letterbox / pillarbox with black padding
        //   3. ensure consistent SAR and pixel format
        //   4. fade-in (optional)
        //   5. fade-out (optional)
        var filterParts: [String] = [
            "scale=\(w):\(h):force_original_aspect_ratio=decrease",
            "pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2:color=black",
            "setsar=1",
            "format=yuv420p"
        ]
        if fadeIn > 0 {
            filterParts.append(
                "fade=t=in:st=0:d=\(String(format: "%.6f", fadeIn))"
            )
        }
        if fadeOut > 0 {
            filterParts.append(
                "fade=t=out:st=\(String(format: "%.6f", fadeOutStart)):d=\(String(format: "%.6f", fadeOut))"
            )
        }
        let vf = filterParts.joined(separator: ",")

        // Use the same codec as the source clips so that concat -c copy
        // produces a single-codec stream. Without this, HEVC clips + H.264
        // image cards cause the player to show black frames for the image card.
        let encoder = videoInfo.codecName == "hevc" ? "libx265" : "libx264"
        var args: [String] = [
            "-y",
            "-loop", "1",
            "-i", imageCard.url.path,
            "-t", String(format: "%.6f", duration),
            "-vf", vf,
            "-r", String(format: "%.6f", videoInfo.fps),
            "-c:v", encoder,
            "-preset", "fast",
            "-pix_fmt", "yuv420p",
            "-an",
            "-f", "mpegts",   // Use MPEG-TS so the concat demuxer handles mixed stream layouts robustly
            outputURL.path
        ]
        let (exitCode, stderr) = try await runProcess(path: ffmpegPath, arguments: args)
        guard exitCode == 0 else {
            throw ExportError.imageCardRenderFailed(index: segmentIndex, stderr: stderr)
        }
    }

    // MARK: - FFmpeg helpers

    // MARK: Resolve binary

    /// Copy the bundled ffmpeg binary to a temp location and ensure it is executable.
    private func resolveFFmpegPath() throws -> String {
        guard let bundledURL = Bundle.main.url(forResource: "ffmpeg", withExtension: nil) else {
            throw ExportError.ffmpegNotFound
        }

        let tmpPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("assembler_ffmpeg_bin")

        // Always overwrite to pick up any updated binary after app reinstall.
        try? FileManager.default.removeItem(at: tmpPath)
        try FileManager.default.copyItem(at: bundledURL, to: tmpPath)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o755)],
            ofItemAtPath: tmpPath.path
        )

        return tmpPath.path
    }

    /// Concatenate clips-only segments using the concat demuxer with stream copy (fast, lossless).
    private func runConcatDemuxer(
        ffmpegPath: String,
        listURL: URL,
        outputURL: URL,
        videoInfo: VideoInfo
    ) async throws {
        var args = [
            "-y",
            "-f",    "concat",
            "-safe", "0",
            "-i",    listURL.path,
            "-c",    "copy",
        ]
        // Apple QuickTime and Finder require the hvc1 codec tag for HEVC in MP4.
        // FFmpeg defaults to hev1 when copying HEVC from MPEG-TS; macOS cannot play hev1.
        if videoInfo.codecName == "hevc" {
            args += ["-tag:v", "hvc1"]
        }
        // Place the moov atom at the beginning so QuickTime can open the file without
        // seeking to the end first (also helps Finder thumbnail/preview generation).
        args += ["-movflags", "+faststart", outputURL.path]

        let (exitCode, stderr) = try await runProcess(path: ffmpegPath, arguments: args)
        guard exitCode == 0 else {
            throw ExportError.concatFailed(stderr: stderr)
        }
    }

    /// Concatenate mixed segments (clips + image cards) using the concat video filter.
    ///
    /// The concat *demuxer* initialises its decoder from the first segment's
    /// VPS/SPS/PPS and does not re-initialise when later segments carry different
    /// parameter sets (hardware-encoded clips vs. software-encoded image cards).
    /// This causes the decoder to output black frames for every segment whose
    /// parameters differ from the first.
    ///
    /// The concat *filter* avoids this entirely: each `-i` is independently
    /// demuxed and decoded, then the decoded frames are concatenated and encoded
    /// once with a single set of parameters.
    private func runConcatFilter(
        ffmpegPath: String,
        segmentURLs: [URL],
        outputURL: URL,
        videoInfo: VideoInfo
    ) async throws {
        var args = ["-y"]

        // Add each segment as a separate input.
        for url in segmentURLs {
            args += ["-i", url.path]
        }

        // Build the filter_complex string.
        //
        // Each input is first normalised to the target resolution, SAR, pixel format,
        // and frame rate before being passed to the concat filter.  This is necessary
        // because clip segments are stream-copied (native pixel dimensions, no rotation
        // metadata in MPEG-TS) while image-card segments are re-encoded at the detected
        // display dimensions.  When these differ the concat filter sees mismatched
        // resolutions and produces frozen / garbled frames.
        let w = videoInfo.width
        let h = videoInfo.height
        let fps = String(format: "%.6f", videoInfo.fps)

        var filterParts: [String] = []
        for i in 0 ..< segmentURLs.count {
            let norm = "[\(i):v]scale=\(w):\(h):force_original_aspect_ratio=decrease," +
                       "pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2:color=black," +
                       "setsar=1,format=yuv420p,fps=fps=\(fps)[v\(i)]"
            filterParts.append(norm)
        }
        let concatInputs = (0 ..< segmentURLs.count).map { "[v\($0)]" }.joined()
        filterParts.append("\(concatInputs)concat=n=\(segmentURLs.count):v=1:a=0[out]")
        let filterComplex = filterParts.joined(separator: ";")
        args += ["-filter_complex", filterComplex, "-map", "[out]"]

        let encoder = videoInfo.codecName == "hevc" ? "libx265" : "libx264"
        let crf     = videoInfo.codecName == "hevc" ? "23" : "18"
        args += ["-c:v", encoder, "-preset", "fast", "-crf", crf, "-pix_fmt", "yuv420p"]
        // Apple QuickTime and Finder require the hvc1 codec tag for HEVC in MP4.
        // libx265 defaults to hev1; macOS cannot play hev1.
        if videoInfo.codecName == "hevc" {
            args += ["-tag:v", "hvc1"]
        }
        // Place the moov atom at the beginning so QuickTime can open the file without
        // seeking to the end first (also helps Finder thumbnail/preview generation).
        args += ["-movflags", "+faststart", "-an", outputURL.path]

        let (exitCode, stderr) = try await runProcess(path: ffmpegPath, arguments: args)
        guard exitCode == 0 else {
            throw ExportError.concatFailed(stderr: stderr)
        }
    }

    /// Run an external process, capturing stderr; returns (exit code, stderr text).
    private func runProcess(
        path: String,
        arguments: [String]
    ) async throws -> (Int32, String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments

            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            process.standardOutput = FileHandle.nullDevice

            process.terminationHandler = { p in
                let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stderr = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: (p.terminationStatus, stderr))
            }

            currentProcess = process

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
