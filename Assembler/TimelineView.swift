import SwiftUI
import UniformTypeIdentifiers

/// Bottom panel: horizontal scroll view showing all timeline items with drag-to-reorder support.
/// Shows insertion point indicators between items; the selected insertion point determines
/// where new clips will be inserted.
struct TimelineView: View {
    @Bindable var project: Project
    /// The index at which new clips will be inserted (0 = before first, count = after last).
    @Binding var insertionIndex: Int
    /// Called when the user taps an existing clip card to open the editor.
    var onClipTap: ((Int, Clip) -> Void)? = nil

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
                // Empty state — still show a single insertion point so user can see it's selected
                HStack(spacing: 0) {
                    insertionPointView(index: 0)
                    Spacer()
                    Text("Double-click a source to add clips")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 8)
            } else {
                // Horizontal scroll with cards and insertion points interleaved
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 0) {
                        // Insertion point before the first card
                        insertionPointView(index: 0)

                        ForEach(Array(project.timeline.items.enumerated()), id: \.element.id) { idx, item in
                            TimelineItemCardView(
                                item: item,
                                isSelected: selectedItemID == item.id,
                                onSelect: {
                                    selectedItemID = item.id
                                    isFocused = true
                                    if case .clip(let clip) = item {
                                        onClipTap?(idx, clip)
                                    }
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

                            // Insertion point after this card
                            insertionPointView(index: idx + 1)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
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

    // MARK: - Insertion point view

    /// A tappable vertical bar indicating a position where new clips can be inserted.
    @ViewBuilder
    private func insertionPointView(index: Int) -> some View {
        let isSelected = insertionIndex == index
        ZStack {
            Rectangle()
                .fill(isSelected ? Color.accentColor : Color.gray.opacity(0.25))
                .frame(width: isSelected ? 4 : 2, height: 80)
        }
        // Wide tap area so it's easy to click
        .frame(width: 20)
        .contentShape(Rectangle())
        .animation(.easeInOut(duration: 0.1), value: isSelected)
        .onTapGesture {
            insertionIndex = index
        }
    }

    // MARK: - Helpers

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
    @Previewable @State var insertionIndex = 0
    let project = Project()
    return TimelineView(project: project, insertionIndex: $insertionIndex)
        .frame(width: 800, height: 180)
}
