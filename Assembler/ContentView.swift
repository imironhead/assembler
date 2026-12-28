import SwiftUI

struct ContentView: View {
    @State private var project = Project()
    @State private var selectedSource: SourceFile? = nil

    var body: some View {
        VSplitView {
            // Top: source list + clip editor
            HSplitView {
                SourceListView(project: project, selectedSource: $selectedSource)
                    .frame(minWidth: 200, maxWidth: 300)

                if let source = selectedSource {
                    ScrollView {
                        ClipEditorView(project: project, source: source)
                    }
                    .frame(minWidth: 500)
                } else {
                    VStack {
                        Text("Select a source file to edit")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 400)

            // Bottom: timeline
            TimelineView(project: project)
                .frame(minHeight: 160, maxHeight: 240)
        }
        .frame(minWidth: 800, minHeight: 600)
    }
}

#Preview {
    ContentView()
}
