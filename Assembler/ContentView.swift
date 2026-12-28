import SwiftUI

struct ContentView: View {
    @State private var project = Project()
    @State private var selectedSource: SourceFile? = nil

    var body: some View {
        VSplitView {
            // Top: source list + clip editor + timeline preview
            HSplitView {
                // Left: source list
                SourceListView(project: project, selectedSource: $selectedSource)
                    .frame(minWidth: 200, maxWidth: 300)

                // Center: clip editor for the selected source
                if let source = selectedSource {
                    ScrollView {
                        ClipEditorView(project: project, source: source)
                    }
                    .frame(minWidth: 400)
                } else {
                    VStack {
                        Text("Select a source file to edit")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minWidth: 400)
                }

                // Right: timeline preview with continuous playback
                TimelinePreviewView(project: project)
                    .frame(minWidth: 320)
            }
            .frame(minHeight: 400)

            // Bottom: timeline with drag-to-reorder
            TimelineView(project: project)
                .frame(minHeight: 160, maxHeight: 240)
        }
        .frame(minWidth: 1050, minHeight: 600)
    }
}

#Preview {
    ContentView()
}
