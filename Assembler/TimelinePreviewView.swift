import SwiftUI
import AVKit

/// Shows continuous preview playback of all clips in the timeline.
/// Provides play/pause, jump-to-beginning controls, and a progress bar.
struct TimelinePreviewView: View {
    let project: Project

    @State private var controller = TimelinePlayerController()

    private var clips: [Clip] {
        project.timeline.items.compactMap {
            if case .clip(let c) = $0 { return c } else { return nil }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Video preview — no native controls; we provide our own below
            VideoPlayerView(player: controller.player, controlsStyle: .none)
                .frame(minHeight: 200)
                .background(Color.black)

            Divider()

            VStack(spacing: 8) {
                // Progress bar
                progressSection

                // Transport controls
                transportControls
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .onAppear {
            controller.rebuild(from: clips)
        }
        .onChange(of: project.timeline.items) { _, _ in
            controller.rebuild(from: clips)
        }
    }

    // MARK: - Subviews

    private var progressSection: some View {
        VStack(spacing: 4) {
            // Scrub bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.secondary.opacity(0.3))
                        .frame(height: 4)
                    if controller.totalDuration > 0 {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.accentColor)
                            .frame(
                                width: geo.size.width
                                    * CGFloat(min(controller.currentTime / controller.totalDuration, 1.0)),
                                height: 4
                            )
                    }
                }
            }
            .frame(height: 4)

            // Time labels
            HStack {
                Text(formatTime(controller.currentTime))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                Spacer()
                Text(formatTime(controller.totalDuration))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var transportControls: some View {
        HStack(spacing: 20) {
            // Jump to beginning
            Button {
                controller.jumpToBeginning()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 18))
            }
            .buttonStyle(.plain)
            .help("Jump to Beginning")

            // Play / Pause
            Button {
                controller.togglePlayPause()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 24))
            }
            .buttonStyle(.plain)
            .disabled(controller.totalDuration == 0)
            .help(controller.isPlaying ? "Pause" : "Play")

            Spacer()

            // Clip count badge
            if !clips.isEmpty {
                Text("\(clips.count) clip\(clips.count == 1 ? "" : "s")")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                Text("No clips in timeline")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Helpers

    /// Formats seconds as M:SS or H:MM:SS.
    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        } else {
            return String(format: "%d:%02d", m, s)
        }
    }
}
