import SwiftUI

/// Sheet displayed while FFmpeg export is running.
/// Shows an indeterminate progress bar, a status message, and a Cancel button.
struct ExportProgressView: View {
    let exporter: FFmpegExporter
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Text("匯出中…")
                .font(.headline)

            ProgressView(value: exporter.progress)
                .progressViewStyle(.linear)
                .frame(width: 300)

            Text(exporter.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 300, alignment: .leading)

            Button("取消") {
                exporter.cancel()
                onCancel()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(30)
        .frame(width: 360)
    }
}
