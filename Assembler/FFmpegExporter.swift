import Foundation
import AVFoundation
import CoreMedia

// MARK: - Errors

enum ExportError: LocalizedError {
    case ffmpegNotFound
    case noClipsInTimeline
    case segmentExtractionFailed(index: Int, stderr: String)
    case imageCardRenderFailed(index: Int, stderr: String)
    case concatFailed(stderr: String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "FFmpeg binary not found in app bundle"
        case .noClipsInTimeline:
            return "No video clips found in timeline"
        case .segmentExtractionFailed(let index, let stderr):
            return "Segment \(index + 1) extraction failed: \(stderr)"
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
}

// MARK: - FFmpegExporter

/// Performs video export via the bundled FFmpeg binary.
///
/// Export steps:
/// 1. Detect output resolution and frame rate from the first Clip using AVFoundation.
/// 2. For each timeline item (in order):
///    - Clip: extract in/out segment with `-c:v copy` (lossless video).
///    - ImageCard: render static image to a video segment matching clip dimensions,
///      with fade-in/out applied via the FFmpeg `fade` filter.
/// 3. Concatenate all segments with the concat demuxer and `-c copy`.
///
/// When image cards are present, all segments are exported as video-only (no audio)
/// to ensure the concat demuxer receives a uniform stream layout. For clip-only
/// timelines, audio streams are preserved via `-c copy`.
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

        // When image cards are present, all segments must be video-only so the
        // concat demuxer receives a uniform stream layout.
        let hasImageCards = items.contains {
            if case .imageCard = $0 { return true } else { return false }
        }

        let total = Double(items.count + 1)   // items + concat pass

        // Temp directory for segment files and concat list
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("assembler_export_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // --- Pass 1: render each timeline item to a segment file ---
        var segmentURLs: [URL] = []
        for (index, item) in items.enumerated() {
            if isCancelled { throw ExportError.cancelled }

            let segURL = tmpDir.appendingPathComponent("segment_\(index).mp4")

            switch item {
            case .clip(let clip):
                await MainActor.run {
                    self.progress = Double(index) / total
                    self.statusMessage = "Extracting clip \(index + 1) of \(items.count)…"
                }
                try await extractSegment(
                    ffmpegPath: ffmpegPath,
                    clip: clip,
                    outputURL: segURL,
                    segmentIndex: index,
                    stripAudio: hasImageCards
                )

            case .imageCard(let card):
                await MainActor.run {
                    self.progress = Double(index) / total
                    self.statusMessage = "Rendering image card \(index + 1) of \(items.count)…"
                }
                try await createImageCardSegment(
                    ffmpegPath: ffmpegPath,
                    imageCard: card,
                    outputURL: segURL,
                    videoInfo: videoInfo,
                    segmentIndex: index
                )
            }

            segmentURLs.append(segURL)
        }

        if isCancelled { throw ExportError.cancelled }

        // --- Pass 2: concat all segments ---
        await MainActor.run {
            self.progress = Double(items.count) / total
            self.statusMessage = "Concatenating segments…"
        }

        let listURL = tmpDir.appendingPathComponent("concat.txt")
        let listContent = segmentURLs
            .map { "file '\($0.path)'" }
            .joined(separator: "\n")
        try listContent.write(to: listURL, atomically: true, encoding: .utf8)

        try await runConcat(
            ffmpegPath: ffmpegPath,
            listURL: listURL,
            outputURL: outputURL
        )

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

        // Apply the preferred transform to get display-oriented dimensions
        // (handles portrait videos where width/height are swapped by rotation).
        let displaySize = naturalSize.applying(transform)
        var width = Int(abs(displaySize.width).rounded())
        var height = Int(abs(displaySize.height).rounded())

        // Fall back to natural size if the transform produced zero dimensions.
        if width == 0 { width = Int(naturalSize.width) }
        if height == 0 { height = Int(naturalSize.height) }

        // Most H.264/H.265 encoders require even dimensions.
        if width % 2 != 0 { width += 1 }
        if height % 2 != 0 { height += 1 }

        let fps = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0

        return VideoInfo(width: width, height: height, fps: fps)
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

        let args: [String] = [
            "-y",
            "-loop", "1",
            "-i", imageCard.url.path,
            "-t", String(format: "%.6f", duration),
            "-vf", vf,
            "-r", String(format: "%.6f", videoInfo.fps),
            "-c:v", "libx264",
            "-preset", "fast",
            "-pix_fmt", "yuv420p",
            "-an",
            outputURL.path
        ]

        let (exitCode, stderr) = try await runProcess(path: ffmpegPath, arguments: args)
        guard exitCode == 0 else {
            throw ExportError.imageCardRenderFailed(index: segmentIndex, stderr: stderr)
        }
    }

    // MARK: - FFmpeg helpers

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

    private func extractSegment(
        ffmpegPath: String,
        clip: Clip,
        outputURL: URL,
        segmentIndex: Int,
        stripAudio: Bool
    ) async throws {
        let inSec  = CMTimeGetSeconds(clip.inPoint)
        let outSec = CMTimeGetSeconds(clip.outPoint)

        // -ss before -i: fast seek (stream copy). The cut aligns to the nearest
        // keyframe; this is acceptable for lossless mode.
        // -avoid_negative_ts make_zero: reset timestamps to start from 0 so that
        // the concat demuxer produces a correct total duration.
        var args = [
            "-y",
            "-ss", String(format: "%.6f", inSec),
            "-to", String(format: "%.6f", outSec),
            "-i",  clip.source.url.path,
            "-c:v", "copy",
            "-avoid_negative_ts", "make_zero"
        ]
        if stripAudio {
            args.append("-an")
        } else {
            args += ["-c:a", "copy"]
        }
        args.append(outputURL.path)

        let (exitCode, stderr) = try await runProcess(path: ffmpegPath, arguments: args)
        guard exitCode == 0 else {
            throw ExportError.segmentExtractionFailed(index: segmentIndex, stderr: stderr)
        }
    }

    private func runConcat(
        ffmpegPath: String,
        listURL: URL,
        outputURL: URL
    ) async throws {
        let args = [
            "-y",
            "-f",    "concat",
            "-safe", "0",
            "-i",    listURL.path,
            "-c",    "copy",
            outputURL.path
        ]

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
