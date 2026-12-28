import SwiftUI
import AssemblerCore

struct ContentView: View {
    @State private var project = Project()

    var body: some View {
        NavigationSplitView {
            SourceListView(project: project)
                .navigationSplitViewColumnWidth(min: 220, ideal: 280)
        } detail: {
            Text("Select a source or import videos to get started.")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 800, minHeight: 600)
    }
}

#Preview {
    ContentView()
}
