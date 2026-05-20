import MusicKit
import SwiftUI

/// Loads feed artwork from HTTPS (Spotify / catalog) or MusicKit `Artwork` (library tracks).
struct FeedArtworkView: View {
    let urlString: String
    /// Device-local artwork for Apple Music library tracks (`musicKit://` URLs).
    var fallbackArtwork: MusicKit.Artwork?

    var body: some View {
        Group {
            if let fallbackArtwork, shouldUseMusicKitArtwork {
                ArtworkImage(fallbackArtwork, width: 300, height: 300)
                    .scaledToFill()
            } else if isRemoteHTTP, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        artworkPlaceholder
                    case .empty:
                        ZStack {
                            artworkPlaceholder
                            ProgressView()
                                .tint(.white)
                        }
                    @unknown default:
                        artworkPlaceholder
                    }
                }
            } else {
                artworkPlaceholder
            }
        }
    }

    private var shouldUseMusicKitArtwork: Bool {
        urlString.isEmpty || URL(string: urlString)?.scheme?.lowercased() == "musickit"
    }

    private var isRemoteHTTP: Bool {
        guard let url = URL(string: urlString), !urlString.isEmpty else { return false }
        let scheme = url.scheme?.lowercased() ?? ""
        return scheme == "https" || scheme == "http"
    }

    private var artworkPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hexString: "#2C2C2E"), Color(hexString: "#1A1A1C")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: 36, weight: .semibold))
                .foregroundColor(.gray.opacity(0.6))
        }
    }
}
