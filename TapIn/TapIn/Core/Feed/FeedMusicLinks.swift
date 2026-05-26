import UIKit

enum FeedMusicLinks {
    static func openInMusicApp(entry: FriendNowPlaying) {
        guard let url = externalURL(for: entry) else { return }
        UIApplication.shared.open(url)
    }

    static func externalURL(for entry: FriendNowPlaying) -> URL? {
        switch entry.musicSource {
        case .spotify:
            guard let id = entry.sourceTrackID, !id.isEmpty else { return nil }
            return URL(string: "https://open.spotify.com/track/\(id)")
        case .appleMusic:
            guard let id = entry.sourceTrackID, !id.isEmpty else { return nil }
            return URL(string: "https://music.apple.com/song/id\(id)")
        case .none:
            return nil
        }
    }

    static func canOpenInMusicApp(entry: FriendNowPlaying) -> Bool {
        externalURL(for: entry) != nil
    }

    static func canPreview(entry: FriendNowPlaying) -> Bool {
        guard let url = entry.previewURL else { return false }
        return !url.isEmpty && URL(string: url) != nil
    }
}
