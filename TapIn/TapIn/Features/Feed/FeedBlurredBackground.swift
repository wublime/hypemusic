import MusicKit
import SwiftUI

/// Soft album-art backdrop for full-screen feed pages.
struct FeedBlurredBackground: View {
    let artworkURL: String
    var fallbackArtwork: MusicKit.Artwork?

    var body: some View {
        ZStack {
            artworkLayer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 48)
                .scaleEffect(1.12)
                .opacity(0.55)
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.5),
                    Color.black.opacity(0.82),
                    Color.black.opacity(0.92)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var artworkLayer: some View {
        if let fallbackArtwork, shouldUseMusicKit {
            ArtworkImage(fallbackArtwork, width: 400, height: 400)
                .scaledToFill()
        } else if let url = URL(string: artworkURL), isRemoteHTTP {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallbackGradient
                }
            }
        } else {
            fallbackGradient
        }
    }

    private var shouldUseMusicKit: Bool {
        artworkURL.isEmpty || URL(string: artworkURL)?.scheme?.lowercased() == "musickit"
    }

    private var isRemoteHTTP: Bool {
        guard let url = URL(string: artworkURL), !artworkURL.isEmpty else { return false }
        let scheme = url.scheme?.lowercased() ?? ""
        return scheme == "https" || scheme == "http"
    }

    private var fallbackGradient: some View {
        LinearGradient(
            colors: [Color(hexString: "#1A1A1C"), Color(hexString: "#0A0A0B")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
