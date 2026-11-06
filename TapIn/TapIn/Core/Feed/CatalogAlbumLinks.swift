import Foundation
import UIKit

/// Deep links for a catalog album (detail page, release alerts, etc.).
struct CatalogAlbumLinks {
    let appleMusicAlbumId: String?
    let appleMusicURL: String?
    let spotifyAlbumId: String?
    let spotifyURL: String?

    init(
        appleMusicAlbumId: String?,
        appleMusicURL: String?,
        spotifyAlbumId: String?,
        spotifyURL: String?
    ) {
        self.appleMusicAlbumId = appleMusicAlbumId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.appleMusicURL = appleMusicURL?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.spotifyAlbumId = spotifyAlbumId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.spotifyURL = spotifyURL?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    init(alert: AlertDTO) {
        self.init(
            appleMusicAlbumId: alert.apple_music_album_id,
            appleMusicURL: alert.apple_music_url,
            spotifyAlbumId: alert.spotify_album_id,
            spotifyURL: alert.spotify_url
        )
    }

    init(detail: AlbumDetail) {
        self.init(
            appleMusicAlbumId: detail.apple_music_album_id ?? detail.spotify_id,
            appleMusicURL: detail.apple_music_url,
            spotifyAlbumId: detail.spotify_album_id,
            spotifyURL: detail.spotify_url
        )
    }

    static func openButtonTitle(preferredService: AppUser.FeedMusicService?) -> String {
        switch preferredService {
        case .spotify: return "Open in Spotify"
        case .appleMusic: return "Open in Apple Music"
        case .none: return "Open in Music"
        }
    }

    @MainActor
    func canOpen(preferredService: AppUser.FeedMusicService?) -> Bool {
        albumURL(preferredService: preferredService) != nil
    }

    @MainActor
    func open(preferredService: AppUser.FeedMusicService?) async {
        guard let url = albumURL(preferredService: preferredService) else { return }
        await UIApplication.shared.open(url)
    }

    @MainActor
    private func albumURL(preferredService: AppUser.FeedMusicService?) -> URL? {
        switch preferredService {
        case .appleMusic:
            if let url = resolvedAppleMusicURL { return url }
            return spotifyWebURL
        case .spotify:
            if let url = spotifyNativeURL ?? spotifyWebURL { return url }
            return resolvedAppleMusicURL
        case .none:
            return spotifyWebURL ?? resolvedAppleMusicURL
        }
    }

    @MainActor
    private var spotifyNativeURL: URL? {
        guard let id = spotifyAlbumId,
              let url = URL(string: "spotify:album:\(id)"),
              UIApplication.shared.canOpenURL(url) else {
            return nil
        }
        return url
    }

    private var spotifyWebURL: URL? {
        if let spotifyURL, let url = URL(string: spotifyURL) {
            return url
        }
        guard let id = spotifyAlbumId else { return nil }
        return URL(string: "https://open.spotify.com/album/\(id)")
    }

    private var resolvedAppleMusicURL: URL? {
        if let appleMusicURL, let url = URL(string: appleMusicURL) {
            return url
        }
        guard let id = appleMusicAlbumId else { return nil }
        return URL(string: "https://music.apple.com/us/album/id\(id)")
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
