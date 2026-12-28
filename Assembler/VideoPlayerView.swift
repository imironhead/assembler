import SwiftUI
import AVKit

/// A SwiftUI wrapper around AVPlayerView for macOS.
/// Displays an AVPlayer with configurable controls style.
struct VideoPlayerView: NSViewRepresentable {
    let player: AVPlayer
    /// Controls style for the AVPlayerView. Defaults to .inline (native transport bar).
    var controlsStyle: AVPlayerViewControlsStyle = .inline

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = controlsStyle
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        nsView.player = player
        nsView.controlsStyle = controlsStyle
    }
}
