import Foundation
import UIKit

enum AlertMusicLinks {
    /// Opens a release alert in the viewer's preferred music app.
    @MainActor
    static func openRelease(
        alert: AlertDTO,
        preferredService: AppUser.FeedMusicService?
    ) async {
        let url = releaseURL(for: alert, preferredService: preferredService)
        guard let url else { return }
        await UIApplication.shared.open(url)
    }

    @MainActor
    static func canOpenRelease(
        alert: AlertDTO,
        preferredService: AppUser.FeedMusicService?
    ) -> Bool {
        releaseURL(for: alert, preferredService: preferredService) != nil
    }

    @MainActor
    private static func releaseURL(
        for alert: AlertDTO,
        preferredService: AppUser.FeedMusicService?
    ) -> URL? {
        switch preferredService {
        case .appleMusic:
            if let url = appleAlbumURL(for: alert) {
                return url
            }
            if let web = alert.apple_music_url?.trimmingCharacters(in: .whitespacesAndNewlines),
               !web.isEmpty,
               let url = URL(string: web) {
                return url
            }
            return spotifyWebFallback(for: alert)
        case .spotify:
            if let native = spotifyNativeAlbumURL(for: alert) {
                return native
            }
            return spotifyWebFallback(for: alert)
        case .none:
            return spotifyWebFallback(for: alert) ?? appleWebFallback(for: alert)
        }
    }

    private static func spotifyNativeAlbumURL(for alert: AlertDTO) -> URL? {
        guard let id = alert.spotify_album_id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty,
              let url = URL(string: "spotify:album:\(id)") else {
            return nil
        }
        if UIApplication.shared.canOpenURL(url) {
            return url
        }
        return nil
    }

    private static func spotifyWebFallback(for alert: AlertDTO) -> URL? {
        if let web = alert.spotify_url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !web.isEmpty,
           let url = URL(string: web) {
            return url
        }
        guard let id = alert.spotify_album_id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            return nil
        }
        return URL(string: "https://open.spotify.com/album/\(id)")
    }

    private static func appleAlbumURL(for alert: AlertDTO) -> URL? {
        if let web = alert.apple_music_url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !web.isEmpty,
           let url = URL(string: web) {
            return url
        }
        guard let id = alert.apple_music_album_id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            return nil
        }
        return URL(string: "https://music.apple.com/us/album/id\(id)")
    }

    private static func appleWebFallback(for alert: AlertDTO) -> URL? {
        appleAlbumURL(for: alert)
    }
}
