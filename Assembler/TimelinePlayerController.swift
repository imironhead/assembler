import Foundation
import AVFoundation
import CoreMedia
import Observation

/// Manages continuous preview playback of all timeline clips using AVMutableComposition.
/// Builds a single composition that respects each clip's in/out points, then plays it
/// with a standard AVPlayer.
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

    /// Rebuilds the AVMutableComposition from the given clips and loads it into the player.
    /// Cancels any in-progress build. Clips must have valid source URLs.
    func rebuild(from clips: [Clip]) {
        buildTask?.cancel()
        player.pause()
        isPlaying = false
        currentTime = 0
        totalDuration = 0

        guard !clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            return
        }

        buildTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.buildAndLoad(clips: clips)
        }
    }

    // MARK: - Private

    @MainActor
    private func buildAndLoad(clips: [Clip]) async {
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { return }
        let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var insertionTime = CMTime.zero
        for clip in clips {
            guard !Task.isCancelled else { return }

            let asset = AVURLAsset(url: clip.source.url)
            let timeRange = CMTimeRange(start: clip.inPoint, end: clip.outPoint)

            // Insert video track segment
            do {
                let vTracks = try await asset.loadTracks(withMediaType: .video)
                if let src = vTracks.first {
                    try videoTrack.insertTimeRange(timeRange, of: src, at: insertionTime)
                }
            } catch {
                // Skip clips whose video tracks fail to load
            }

            // Insert audio track segment (optional — video-only clips are fine)
            do {
                let aTracks = try await asset.loadTracks(withMediaType: .audio)
                if let src = aTracks.first, let at = audioTrack {
                    try at.insertTimeRange(timeRange, of: src, at: insertionTime)
                }
            } catch {
                // Skip clips whose audio tracks fail to load
            }

            insertionTime = insertionTime + clip.duration
        }

        guard !Task.isCancelled else { return }

        removeObservers()
        let item = AVPlayerItem(asset: composition)
        player.replaceCurrentItem(with: item)
        totalDuration = CMTimeGetSeconds(insertionTime)
        setupObservers()
    }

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
