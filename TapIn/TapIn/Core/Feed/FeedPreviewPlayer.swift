import AVFoundation
internal import Combine
import Foundation

/// Plays 30s preview clips from feed rows (`preview_url`).
@MainActor
final class FeedPreviewPlayer: ObservableObject {
    static let shared = FeedPreviewPlayer()

    @Published private(set) var playingEntryId: String?

    private var player: AVPlayer?

    private init() {}

    func togglePreview(for entry: FriendNowPlaying) {
        guard let urlString = entry.previewURL,
              let url = URL(string: urlString),
              !urlString.isEmpty else {
            stop()
            return
        }

        if playingEntryId == entry.id {
            stop()
            return
        }

        stop()
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        playingEntryId = entry.id
        player?.play()
    }

    func stop() {
        player?.pause()
        player = nil
        playingEntryId = nil
    }

    var isPlaying: Bool { playingEntryId != nil }
}
