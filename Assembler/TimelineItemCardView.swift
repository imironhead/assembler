import SwiftUI
import AVFoundation
import CoreMedia

/// A card representing a single timeline item (clip or image card).
/// Displays a thumbnail, source filename, and duration.
struct TimelineItemCardView: View {
    let item: TimelineItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: NSImage? = nil

    // MARK: - Computed properties

    private var filename: String {
        switch item {
        case .clip(let clip):
            return clip.source.url.lastPathComponent
        case .imageCard(let card):
            return card.url.lastPathComponent
        }
    }

    private var durationText: String {
        let seconds: Double
        switch item {
        case .clip(let clip):
            seconds = CMTimeGetSeconds(clip.duration)
        case .imageCard(let card):
            seconds = CMTimeGetSeconds(card.duration)
        }
        return formatDuration(seconds)
    }

    private func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00.0" }
        let totalSeconds = Int(seconds)
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        let frac = Int((seconds - Double(totalSeconds)) * 10)
        if h > 0 {
            return String(format: "%d:%02d:%02d.%d", h, m, s, frac)
        } else {
            return String(format: "%d:%02d.%d", m, s, frac)
        }
    }

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Thumbnail area
            ZStack {
                Rectangle()
                    .fill(Color.gray.opacity(0.2))

                if let img = thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .clipped()
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 20))
                        .foregroundColor(.secondary)
                }
            }
            .frame(height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            // Filename
            Text(filename)
                .font(.system(size: 14))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Duration
            Text(durationText)
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(6)
        .frame(width: 148)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected
                      ? Color.accentColor.opacity(0.15)
                      : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isSelected ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .contextMenu {
            Button("Delete") { onDelete() }
        }
        .task(id: item.id) {
            await loadThumbnail()
        }
    }

    // MARK: - Thumbnail loading

    private func loadThumbnail() async {
        switch item {
        case .imageCard(let card):
            if let img = NSImage(contentsOf: card.url) {
                thumbnail = img
            }
            return

        case .clip(let clip):
            let url = clip.source.url
            let time = clip.inPoint

            let cgImage = await Task.detached(priority: .background) {
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 160, height: 100)
                generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
                return try? generator.copyCGImage(at: time, actualTime: nil)
            }.value

            if let cgImage {
                thumbnail = NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: cgImage.width, height: cgImage.height)
                )
            }
        }
    }
}
