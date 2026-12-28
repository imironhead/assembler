import SwiftUI
import UniformTypeIdentifiers

/// Bottom panel: horizontal scroll view showing all timeline items with drag-to-reorder support.
struct TimelineView: View {
    @Bindable var project: Project

    @State private var selectedItemID: UUID? = nil
    @State private var draggingID: UUID? = nil
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("Timeline")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                let count = project.timeline.items.count
                Text("\(count) clip\(count == 1 ? "" : "s")")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Divider()

            if project.timeline.items.isEmpty {
                // Empty state
                HStack {
                    Spacer()
                    Text("Add clips using the editor above")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Horizontal scroll with cards
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 8) {
                        ForEach(project.timeline.items) { item in
                            TimelineItemCardView(
                                item: item,
                                isSelected: selectedItemID == item.id,
                                onSelect: {
                                    selectedItemID = item.id
                                    isFocused = true
                                },
                                onDelete: { deleteItem(item) }
                            )
                            .onDrag {
                                draggingID = item.id
                                return NSItemProvider(object: item.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [.plainText],
                                delegate: TimelineDropDelegate(
                                    targetID: item.id,
                                    timeline: project.timeline,
                                    draggingID: $draggingID
                                )
                            )
                        }
                    }
                    .padding(8)
                }
                .focusable()
                .focused($isFocused)
                .onKeyPress(.delete) {
                    guard let id = selectedItemID,
                          let idx = project.timeline.items.firstIndex(where: { $0.id == id })
                    else { return .ignored }
                    project.timeline.remove(at: idx)
                    selectedItemID = nil
                    return .handled
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func deleteItem(_ item: TimelineItem) {
        guard let idx = project.timeline.items.firstIndex(where: { $0.id == item.id }) else { return }
        project.timeline.remove(at: idx)
        if selectedItemID == item.id {
            selectedItemID = nil
        }
    }
}

// MARK: - Drag-and-drop delegate

/// Handles real-time reordering as an item is dragged over other items.
private struct TimelineDropDelegate: DropDelegate {
    let targetID: UUID
    let timeline: Timeline
    @Binding var draggingID: UUID?

    func dropEntered(info: DropInfo) {
        guard let draggingID,
              draggingID != targetID,
              let fromIndex = timeline.items.firstIndex(where: { $0.id == draggingID }),
              let toIndex = timeline.items.firstIndex(where: { $0.id == targetID })
        else { return }

        withAnimation(.easeInOut(duration: 0.2)) {
            timeline.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func validateDrop(info: DropInfo) -> Bool {
        return draggingID != nil
    }
}

#Preview {
    let project = Project()
    return TimelineView(project: project)
        .frame(width: 800, height: 180)
}
