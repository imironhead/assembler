import SwiftUI
import AVFoundation
import CoreMedia

/// Right panel: video preview with in/out point controls for a selected source file.
struct ClipEditorView: View {
    @Bindable var project: Project
    let source: SourceFile

    @State private var player: AVPlayer
    @State private var inSeconds: Double = 0
    @State private var outSeconds: Double = 0
    @State private var inText: String = "00:00:00.00"
    @State private var outText: String = "00:00:00.00"
    @State private var validationError: String? = nil
    @State private var currentTime: Double = 0
    @State private var timeObserverToken: Any? = nil

    private var duration: Double {
        CMTimeGetSeconds(source.duration)
    }

    init(project: Project, source: SourceFile) {
        self.project = project
        self.source = source
        let p = AVPlayer(url: source.url)
        _player = State(initialValue: p)
        let dur = CMTimeGetSeconds(source.duration)
        _outSeconds = State(initialValue: dur > 0 ? dur : 0)
        _outText = State(initialValue: Self.formatTime(dur > 0 ? dur : 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Video preview
            VideoPlayerView(player: player)
                .frame(minHeight: 300)

            // Current playback time
            Text("Current: \(Self.formatTime(currentTime))")
                .font(.system(size: 14, design: .monospaced))
                .foregroundColor(.secondary)

            Divider()

            // In point
            VStack(alignment: .leading, spacing: 6) {
                Text("In Point")
                    .font(.system(size: 14, weight: .semibold))

                HStack(spacing: 8) {
                    TextField("HH:MM:SS.ss", text: $inText)
                        .font(.system(size: 14, design: .monospaced))
                        .frame(width: 120)
                        .onSubmit { applyInText() }

                    Button("Set to Current") {
                        inSeconds = currentTime
                        inText = Self.formatTime(currentTime)
                        validate()
                    }
                    .font(.system(size: 14))
                }

                if duration > 0 {
                    Slider(value: $inSeconds, in: 0...max(duration, 0.001)) { editing in
                        if !editing {
                            inText = Self.formatTime(inSeconds)
                            validate()
                        }
                    }
                    .onChange(of: inSeconds) { _, new in
                        inText = Self.formatTime(new)
                    }
                }
            }

            // Out point
            VStack(alignment: .leading, spacing: 6) {
                Text("Out Point")
                    .font(.system(size: 14, weight: .semibold))

                HStack(spacing: 8) {
                    TextField("HH:MM:SS.ss", text: $outText)
                        .font(.system(size: 14, design: .monospaced))
                        .frame(width: 120)
                        .onSubmit { applyOutText() }

                    Button("Set to Current") {
                        outSeconds = currentTime
                        outText = Self.formatTime(currentTime)
                        validate()
                    }
                    .font(.system(size: 14))
                }

                if duration > 0 {
                    Slider(value: $outSeconds, in: 0...max(duration, 0.001)) { editing in
                        if !editing {
                            outText = Self.formatTime(outSeconds)
                            validate()
                        }
                    }
                    .onChange(of: outSeconds) { _, new in
                        outText = Self.formatTime(new)
                    }
                }
            }

            // Validation error
            if let error = validationError {
                Text(error)
                    .font(.system(size: 14))
                    .foregroundColor(.red)
            }

            // Add to timeline button
            Button("Add to Timeline") {
                addToTimeline()
            }
            .font(.system(size: 16, weight: .semibold))
            .disabled(validationError != nil)
            .padding(.top, 4)
        }
        .padding(16)
        .onAppear { setupTimeObserver() }
        .onDisappear { removeTimeObserver() }
        .onChange(of: source.id) { _, _ in
            resetForNewSource()
        }
    }

    // MARK: - Helpers

    private func applyInText() {
        if let seconds = Self.parseTime(inText) {
            inSeconds = seconds
        } else {
            inText = Self.formatTime(inSeconds)
        }
        validate()
    }

    private func applyOutText() {
        if let seconds = Self.parseTime(outText) {
            outSeconds = seconds
        } else {
            outText = Self.formatTime(outSeconds)
        }
        validate()
    }

    private func validate() {
        if inSeconds >= outSeconds {
            validationError = "In point must be before out point."
        } else {
            validationError = nil
        }
    }

    private func addToTimeline() {
        guard validationError == nil else { return }
        let inPoint = CMTime(seconds: inSeconds, preferredTimescale: 600)
        let outPoint = CMTime(seconds: outSeconds, preferredTimescale: 600)
        let clip = Clip(source: source, inPoint: inPoint, outPoint: outPoint)
        project.timeline.append(.clip(clip))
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

    private func resetForNewSource() {
        removeTimeObserver()
        player.replaceCurrentItem(with: AVPlayerItem(url: source.url))
        let dur = CMTimeGetSeconds(source.duration)
        inSeconds = 0
        outSeconds = dur > 0 ? dur : 0
        inText = Self.formatTime(0)
        outText = Self.formatTime(dur > 0 ? dur : 0)
        validationError = nil
        currentTime = 0
        setupTimeObserver()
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
