import SwiftUI
import AVFoundation
import CoreMedia

// MARK: - ClipEditorContext

/// Identifies whether the clip editor sheet is creating a new clip or editing an existing one.
enum ClipEditorContext: Identifiable {
    /// Creating a new clip from a source file.
    case new(source: SourceFile)
    /// Editing an existing clip at a specific timeline index.
    case edit(clip: Clip, index: Int)

    var id: String {
        switch self {
        case .new(let source): return "new_\(source.id)"
        case .edit(let clip, _): return "edit_\(clip.id)"
        }
    }

    var source: SourceFile {
        switch self {
        case .new(let source): return source
        case .edit(let clip, _): return clip.source
        }
    }

    var isEditing: Bool {
        if case .edit = self { return true }
        return false
    }
}

// MARK: - ClipEditorSheet

/// Popup sheet for creating a new clip or editing an existing clip's in/out points.
/// Presented as a macOS sheet from the main window.
struct ClipEditorSheet: View {
    let context: ClipEditorContext
    /// Called when the user confirms with the resulting in/out times.
    let onConfirm: (CMTime, CMTime) -> Void
    let onCancel: () -> Void

    @State private var player: AVPlayer
    @State private var inSeconds: Double
    @State private var outSeconds: Double
    @State private var inText: String
    @State private var outText: String
    @State private var validationError: String? = nil
    @State private var currentTime: Double = 0
    @State private var timeObserverToken: Any? = nil

    private var source: SourceFile { context.source }

    private var duration: Double {
        CMTimeGetSeconds(source.duration)
    }

    init(
        context: ClipEditorContext,
        onConfirm: @escaping (CMTime, CMTime) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.context = context
        self.onConfirm = onConfirm
        self.onCancel = onCancel

        let p = AVPlayer(url: context.source.url)
        _player = State(initialValue: p)

        switch context {
        case .new(let src):
            let dur = CMTimeGetSeconds(src.duration)
            _inSeconds = State(initialValue: 0)
            _outSeconds = State(initialValue: dur > 0 ? dur : 0)
            _inText = State(initialValue: Self.formatTime(0))
            _outText = State(initialValue: Self.formatTime(dur > 0 ? dur : 0))
        case .edit(let clip, _):
            let inSec = CMTimeGetSeconds(clip.inPoint)
            let outSec = CMTimeGetSeconds(clip.outPoint)
            _inSeconds = State(initialValue: inSec)
            _outSeconds = State(initialValue: outSec)
            _inText = State(initialValue: Self.formatTime(inSec))
            _outText = State(initialValue: Self.formatTime(outSec))
            p.seek(to: clip.inPoint)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Text(context.isEditing ? "Edit Clip" : "New Clip")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                Text(source.url.lastPathComponent)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 200)
            }

            // Video preview
            VideoPlayerView(player: player)
                .frame(minHeight: 240)

            // Current playback time
            Text("Current: \(Self.formatTime(currentTime))")
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(.secondary)

            Divider()

            // In point
            VStack(alignment: .leading, spacing: 6) {
                Text("In Point")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("HH:MM:SS.ss", text: $inText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 110)
                        .onSubmit { applyInText() }
                    Button("Set to Current") {
                        inSeconds = currentTime
                        inText = Self.formatTime(currentTime)
                        validate()
                    }
                    .font(.system(size: 13))
                }
                if duration > 0 {
                    Slider(value: $inSeconds, in: 0...max(duration, 0.001)) { editing in
                        if !editing { inText = Self.formatTime(inSeconds); validate() }
                    }
                    .onChange(of: inSeconds) { _, new in inText = Self.formatTime(new) }
                }
            }

            // Out point
            VStack(alignment: .leading, spacing: 6) {
                Text("Out Point")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("HH:MM:SS.ss", text: $outText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 110)
                        .onSubmit { applyOutText() }
                    Button("Set to Current") {
                        outSeconds = currentTime
                        outText = Self.formatTime(currentTime)
                        validate()
                    }
                    .font(.system(size: 13))
                }
                if duration > 0 {
                    Slider(value: $outSeconds, in: 0...max(duration, 0.001)) { editing in
                        if !editing { outText = Self.formatTime(outSeconds); validate() }
                    }
                    .onChange(of: outSeconds) { _, new in outText = Self.formatTime(new) }
                }
            }

            // Validation error
            if let error = validationError {
                Text(error)
                    .font(.system(size: 13))
                    .foregroundColor(.red)
            }

            Divider()

            // Action buttons
            HStack {
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(context.isEditing ? "Update Clip" : "Add to Timeline") {
                    confirmEdit()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(validationError != nil)
                .font(.system(size: 14, weight: .semibold))
            }
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 520)
        .onAppear { setupTimeObserver() }
        .onDisappear { removeTimeObserver() }
    }

    // MARK: - Actions

    private func confirmEdit() {
        guard validationError == nil else { return }
        let inPoint = CMTime(seconds: inSeconds, preferredTimescale: 600)
        let outPoint = CMTime(seconds: outSeconds, preferredTimescale: 600)
        onConfirm(inPoint, outPoint)
    }

    // MARK: - Helpers

    private func applyInText() {
        if let seconds = Self.parseTime(inText) { inSeconds = seconds }
        else { inText = Self.formatTime(inSeconds) }
        validate()
    }

    private func applyOutText() {
        if let seconds = Self.parseTime(outText) { outSeconds = seconds }
        else { outText = Self.formatTime(outSeconds) }
        validate()
    }

    private func validate() {
        validationError = inSeconds >= outSeconds ? "In point must be before out point." : nil
    }

    private func setupTimeObserver() {
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { time in
            currentTime = CMTimeGetSeconds(time)
        }
    }

    private func removeTimeObserver() {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
    }

    // MARK: - Time formatting

    /// Formats seconds as HH:MM:SS.ss
    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00:00.00" }
        let h = Int(seconds / 3600)
        let m = Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)
        let s = seconds.truncatingRemainder(dividingBy: 60)
        return String(format: "%02d:%02d:%05.2f", h, m, s)
    }

    /// Parses HH:MM:SS.ss to seconds. Returns nil on invalid input.
    static func parseTime(_ string: String) -> Double? {
        let parts = string.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]),
              h >= 0, m >= 0, m < 60, s >= 0, s < 60 else { return nil }
        return h * 3600 + m * 60 + s
    }
}
