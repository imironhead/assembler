import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// Left panel: lists all imported source files and allows importing new ones.
/// Double-clicking a source opens the appropriate editor sheet.
struct SourceListView: View {
    @Bindable var project: Project
    @Binding var selectedSource: SourceFile?
    /// Called when the user double-clicks a source file.
    var onDoubleClick: (SourceFile) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            List(project.sources) { source in
                HStack(spacing: 6) {
                    // Icon distinguishes video from image sources
                    Image(systemName: source.kind == .image ? "photo" : "film")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .frame(width: 16)
                    Text(source.url.lastPathComponent)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
                .listRowBackground(
                    selectedSource?.id == source.id
                        ? Color.accentColor.opacity(0.15)
                        : Color.clear
                )
                // Double-click: open editor sheet
                .onTapGesture(count: 2) {
                    selectedSource = source
                    onDoubleClick(source)
                }
                // Single-click: select for visual feedback
                .onTapGesture(count: 1) {
                    selectedSource = source
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 200)

            Divider()

            HStack(spacing: 0) {
                Button("Import Video…") {
                    importVideos()
                }
                .font(.system(size: 14))
                .padding(8)

                Divider().frame(height: 20)

                Button("Import Image…") {
                    importImages()
                }
                .font(.system(size: 14))
                .padding(8)
            }
        }
    }

    private func importVideos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            loadVideoSource(url: url)
        }
    }

    private func importImages() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png]

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            let source = SourceFile(url: url, duration: .zero, kind: .image)
            project.addSource(source)
        }
    }

    private func loadVideoSource(url: URL) {
        let asset = AVURLAsset(url: url)
        Task {
            let duration: CMTime
            do {
                let (dur, _) = try await asset.load(.duration, .tracks)
                duration = dur
            } catch {
                duration = .zero
            }
            await MainActor.run {
                let source = SourceFile(url: url, duration: duration, kind: .video)
                project.addSource(source)
            }
        }
    }
}
