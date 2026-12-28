import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import AssemblerCore

/// Left sidebar that lists imported source video files and provides an import button.
struct SourceListView: View {
    var project: Project

    var body: some View {
        VStack(spacing: 0) {
            if project.sources.isEmpty {
                emptyState
            } else {
                List(project.sources) { source in
                    SourceRowView(source: source)
                }
                .listStyle(.sidebar)
            }

            Divider()

            Button(action: importFiles) {
                Label("Import Videos", systemImage: "plus.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .navigationTitle("Sources")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "film.stack")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("No Videos")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Click Import Videos to add files.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "m4v") ?? .mpeg4Movie,
        ]
        panel.message = "Choose video files to import"
        panel.prompt = "Import"

        guard panel.runModal() == .OK else { return }

        // Filter out URLs already present in the project
        let newURLs = panel.urls.filter { !project.containsSource(url: $0) }

        Task {
            for url in newURLs {
                let asset = AVURLAsset(url: url)
                let duration: CMTime
                do {
                    duration = try await asset.load(.duration)
                } catch {
                    duration = .zero
                }
                let source = SourceFile(url: url, duration: duration)
                await MainActor.run {
                    project.addSource(source)
                }
            }
        }
    }
}
