import SwiftUI
import CoreMedia

// MARK: - ImageCardEditorSheet

/// Popup sheet for configuring a new image card before inserting it into the timeline.
/// Allows setting the display duration and fade-in/fade-out durations.
struct ImageCardEditorSheet: View {
    let source: SourceFile
    let onConfirm: (CMTime, Double, Double) -> Void
    let onCancel: () -> Void

    @State private var durationSeconds: Double = 3.0
    @State private var durationText: String = "3.0"
    @State private var fadeInDuration: Double = 0.5
    @State private var fadeInText: String = "0.5"
    @State private var fadeOutDuration: Double = 0.5
    @State private var fadeOutText: String = "0.5"
    @State private var validationError: String? = nil

    private var image: NSImage? {
        NSImage(contentsOf: source.url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Text("New Image Card")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                Text(source.url.lastPathComponent)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 200)
            }

            // Image preview
            ZStack {
                Rectangle()
                    .fill(Color.black)
                if let img = image {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .frame(minHeight: 180)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            Divider()

            // Duration
            VStack(alignment: .leading, spacing: 6) {
                Text("Display Duration (seconds)")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("3.0", text: $durationText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 80)
                        .onSubmit { applyDurationText() }
                    Stepper("", value: $durationSeconds, in: 0.5...60.0, step: 0.5) { _ in
                        durationText = formatDouble(durationSeconds)
                        validate()
                    }
                    .labelsHidden()
                }
            }

            // Fade-in
            VStack(alignment: .leading, spacing: 6) {
                Text("Fade-In Duration (seconds)")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("0.5", text: $fadeInText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 80)
                        .onSubmit { applyFadeInText() }
                    Stepper("", value: $fadeInDuration, in: 0.0...10.0, step: 0.1) { _ in
                        fadeInText = formatDouble(fadeInDuration)
                        validate()
                    }
                    .labelsHidden()
                }
            }

            // Fade-out
            VStack(alignment: .leading, spacing: 6) {
                Text("Fade-Out Duration (seconds)")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("0.5", text: $fadeOutText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 80)
                        .onSubmit { applyFadeOutText() }
                    Stepper("", value: $fadeOutDuration, in: 0.0...10.0, step: 0.1) { _ in
                        fadeOutText = formatDouble(fadeOutDuration)
                        validate()
                    }
                    .labelsHidden()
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
                Button("Add to Timeline") {
                    confirmAdd()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(validationError != nil)
                .font(.system(size: 14, weight: .semibold))
            }
        }
        .padding(20)
        .frame(minWidth: 400, minHeight: 420)
    }

    // MARK: - Actions

    private func confirmAdd() {
        guard validationError == nil else { return }
        let duration = CMTime(seconds: durationSeconds, preferredTimescale: 600)
        onConfirm(duration, fadeInDuration, fadeOutDuration)
    }

    // MARK: - Validation

    private func applyDurationText() {
        if let v = Double(durationText), v > 0 {
            durationSeconds = v
        } else {
            durationText = formatDouble(durationSeconds)
        }
        validate()
    }

    private func applyFadeInText() {
        if let v = Double(fadeInText), v >= 0 {
            fadeInDuration = v
        } else {
            fadeInText = formatDouble(fadeInDuration)
        }
        validate()
    }

    private func applyFadeOutText() {
        if let v = Double(fadeOutText), v >= 0 {
            fadeOutDuration = v
        } else {
            fadeOutText = formatDouble(fadeOutDuration)
        }
        validate()
    }

    private func validate() {
        let totalFade = fadeInDuration + fadeOutDuration
        if durationSeconds <= 0 {
            validationError = "Display duration must be greater than 0."
        } else if totalFade > durationSeconds {
            validationError = "Fade-in + fade-out exceeds display duration."
        } else {
            validationError = nil
        }
    }

    private func formatDouble(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
