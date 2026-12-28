import SwiftUI
import AVFoundation

/// Left panel: lists all imported source files and allows importing new ones.
/// Double-clicking a source opens the clip editor sheet.
struct SourceListView: View {
    @Bindable var project: Project
    @Binding var selectedSource: SourceFile?
    /// Called when the user double-clicks a source file to create a new clip.
    var onDoubleClick: (SourceFile) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            List(project.sources) { source in
                Text(source.url.lastPathComponent)
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .listRowBackground(
                        selectedSource?.id == source.id
                            ? Color.accentColor.opacity(0.15)
                            : Color.clear
                    )
                    // Double-click: open clip editor sheet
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

            Button("Import Video…") {
                importVideos()
            }
            .font(.system(size: 14))
            .padding(8)
        }
    }

    private func importVideos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            loadSource(url: url)
        }
    }

    private func loadSource(url: URL) {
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
                let source = SourceFile(url: url, duration: duration)
                project.addSource(source)
            }
        }
    }
}
