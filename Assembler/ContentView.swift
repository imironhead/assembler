import SwiftUI
import CoreMedia

struct ContentView: View {
    @State private var project = Project()
    @State private var selectedSource: SourceFile? = nil
    /// Index in the timeline where the next new clip will be inserted.
    /// Defaults to the end (items.count). Clamped on use to stay in bounds.
    @State private var insertionIndex: Int = 0
    /// Non-nil when the clip editor sheet is open.
    @State private var clipEditorContext: ClipEditorContext? = nil
    /// Non-nil when the image card editor sheet is open.
    @State private var imageCardEditorSource: SourceFile? = nil

    var body: some View {
        VSplitView {
            // Top: 2-column layout (source list + timeline preview)
            HSplitView {
                // Left: source list
                SourceListView(
                    project: project,
                    selectedSource: $selectedSource,
                    onDoubleClick: { source in
                        handleSourceDoubleClick(source)
                    }
                )
                .frame(minWidth: 200, maxWidth: 300)

                // Right: continuous timeline preview
                TimelinePreviewView(project: project)
                    .frame(minWidth: 400)
            }
            .frame(minHeight: 400)

            // Bottom: timeline with insertion points and drag-to-reorder
            TimelineView(
                project: project,
                insertionIndex: $insertionIndex,
                onClipTap: { index, clip in
                    openClipEditor(clip: clip, at: index)
                }
            )
            .frame(minHeight: 160, maxHeight: 240)
        }
        .frame(minWidth: 800, minHeight: 600)
        // Clamp insertionIndex whenever timeline items change (e.g. after deletion)
        .onChange(of: project.timeline.items.count) { _, newCount in
            if insertionIndex > newCount {
                insertionIndex = newCount
            }
        }
        .sheet(item: $clipEditorContext) { context in
            ClipEditorSheet(
                context: context,
                onConfirm: { inPoint, outPoint in
                    handleClipConfirm(context: context, inPoint: inPoint, outPoint: outPoint)
                    clipEditorContext = nil
                },
                onCancel: {
                    clipEditorContext = nil
                }
            )
        }
        .sheet(item: $imageCardEditorSource) { source in
            ImageCardEditorSheet(
                source: source,
                onConfirm: { duration, fadeIn, fadeOut in
                    handleImageCardConfirm(source: source, duration: duration,
                                          fadeIn: fadeIn, fadeOut: fadeOut)
                    imageCardEditorSource = nil
                },
                onCancel: {
                    imageCardEditorSource = nil
                }
            )
        }
        .onAppear {
            // Set default insertion index to end of timeline
            insertionIndex = project.timeline.items.count
        }
    }

    // MARK: - Sheet helpers

    private func handleSourceDoubleClick(_ source: SourceFile) {
        let clampedIndex = min(insertionIndex, project.timeline.items.count)
        insertionIndex = clampedIndex
        switch source.kind {
        case .video:
            clipEditorContext = .new(source: source)
        case .image:
            imageCardEditorSource = source
        }
    }

    private func openClipEditor(clip: Clip, at index: Int) {
        clipEditorContext = .edit(clip: clip, index: index)
    }

    private func handleClipConfirm(context: ClipEditorContext, inPoint: CMTime, outPoint: CMTime) {
        switch context {
        case .new(let source):
            let clip = Clip(source: source, inPoint: inPoint, outPoint: outPoint)
            let targetIndex = min(insertionIndex, project.timeline.items.count)
            project.timeline.insert(.clip(clip), at: targetIndex)
            insertionIndex = targetIndex + 1

        case .edit(let clip, let index):
            guard index < project.timeline.items.count else { return }
            var updatedClip = clip
            updatedClip.inPoint = inPoint
            updatedClip.outPoint = outPoint
            project.timeline.items[index] = .clip(updatedClip)
        }
    }

    private func handleImageCardConfirm(
        source: SourceFile,
        duration: CMTime,
        fadeIn: Double,
        fadeOut: Double
    ) {
        let card = ImageCard(
            url: source.url,
            duration: duration,
            fadeInDuration: fadeIn,
            fadeOutDuration: fadeOut
        )
        let targetIndex = min(insertionIndex, project.timeline.items.count)
        project.timeline.insert(.imageCard(card), at: targetIndex)
        insertionIndex = targetIndex + 1
    }
}

#Preview {
    ContentView()
}
