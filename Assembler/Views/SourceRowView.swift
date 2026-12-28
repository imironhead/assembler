import SwiftUI
import AVFoundation
import CoreMedia
import AssemblerCore

/// A single row in the source list showing thumbnail, filename, and duration.
struct SourceRowView: View {
    let source: SourceFile
    @State private var thumbnail: NSImage? = nil

    var body: some View {
        HStack(spacing: 10) {
            thumbnailView

            VStack(alignment: .leading, spacing: 4) {
                Text(source.url.lastPathComponent)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(2)

                Text(formatDuration(source.duration))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()
        }
        .padding(.vertical, 4)
        .task(id: source.id) {
            thumbnail = await generateThumbnail(url: source.url)
        }
    }

    @ViewBuilder
    private var thumbnailView: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
                    .overlay {
                        Image(systemName: "film")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 72, height: 42)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    // MARK: - Helpers

    private func formatDuration(_ time: CMTime) -> String {
        guard time.isValid, !time.isIndefinite, time.seconds >= 0 else { return "--:--" }
        let totalSeconds = Int(time.seconds)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func generateThumbnail(url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 144, height: 84)

        do {
            let (cgImage, _) = try await generator.image(at: .zero)
            return NSImage(cgImage: cgImage, size: NSSize(width: 72, height: 42))
        } catch {
            return nil
        }
    }
}
