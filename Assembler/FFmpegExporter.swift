import Foundation
import CoreMedia

// MARK: - Errors

enum ExportError: LocalizedError {
    case ffmpegNotFound
    case noClipsInTimeline
    case segmentExtractionFailed(index: Int, stderr: String)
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
        case .concatFailed(let stderr):
            return "Concatenation failed: \(stderr)"
        case .cancelled:
            return "Export was cancelled"
        }
    }
}

// MARK: - FFmpegExporter

/// Performs lossless video-only export via the bundled FFmpeg binary.
///
/// Export steps:
/// 1. Each Clip's in/out segment is extracted to a temp file with `-c copy`.
/// 2. All segments are concatenated with the concat demuxer and `-c copy`.
///
/// Image cards in the timeline are skipped (handled in a future milestone).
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
        // Collect only video clips; skip image cards (out of scope for M3).
        let clips = items.compactMap { item -> Clip? in
            if case .clip(let c) = item { return c }
            return nil
        }
        guard !clips.isEmpty else { throw ExportError.noClipsInTimeline }

        let ffmpegPath = try resolveFFmpegPath()
        let total = Double(clips.count + 1)   // segments + final concat pass

        // Temp directory for segment files and concat list
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("assembler_export_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // --- Pass 1: extract each segment ---
        var segmentURLs: [URL] = []
        for (index, clip) in clips.enumerated() {
            if isCancelled { throw ExportError.cancelled }

            await MainActor.run {
                self.progress = Double(index) / total
                self.statusMessage = "Extracting segment \(index + 1) of \(clips.count)…"
            }

            let segURL = tmpDir.appendingPathComponent("segment_\(index).mp4")
            try await extractSegment(
                ffmpegPath: ffmpegPath,
                clip: clip,
                outputURL: segURL,
                segmentIndex: index
            )
            segmentURLs.append(segURL)
        }

        if isCancelled { throw ExportError.cancelled }

        // --- Pass 2: concat all segments ---
        await MainActor.run {
            self.progress = Double(clips.count) / total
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
        segmentIndex: Int
    ) async throws {
        let inSec  = CMTimeGetSeconds(clip.inPoint)
        let outSec = CMTimeGetSeconds(clip.outPoint)

        // -ss before -i: fast seek (stream copy). The cut aligns to the nearest
        // keyframe; this is acceptable for lossless mode.
        let args = [
            "-y",
            "-ss", String(format: "%.6f", inSec),
            "-to", String(format: "%.6f", outSec),
            "-i",  clip.source.url.path,
            "-c",  "copy",
            outputURL.path
        ]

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
