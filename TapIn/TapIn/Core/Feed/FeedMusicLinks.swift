import Foundation
import MusicKit
import UIKit

enum FeedMusicLinks {
    /// Opens the track in the viewer's preferred music app (not the friend's source).
    @MainActor
    static func openInMusicApp(
        entry: FriendNowPlaying,
        preferredService: AppUser.FeedMusicService?
    ) async {
        guard let target = preferredService ?? entry.musicSource else { return }

        if target == entry.musicSource, let url = directURL(for: entry, service: target) {
            await UIApplication.shared.open(url)
            return
        }

        let url: URL?
        switch target {
        case .appleMusic:
            url = await resolveAppleMusicURL(for: entry)
        case .spotify:
            url = await resolveSpotifyURL(for: entry)
        }

        if let url {
            await UIApplication.shared.open(url)
        }
    }

    static func canOpenInMusicApp(
        entry: FriendNowPlaying,
        preferredService: AppUser.FeedMusicService?
    ) -> Bool {
        guard let target = preferredService ?? entry.musicSource else { return false }

        if target == entry.musicSource {
            return directURL(for: entry, service: target) != nil
        }

        let title = entry.songTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = entry.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && !artist.isEmpty
    }

    static func openButtonLabel(preferredService: AppUser.FeedMusicService?) -> String {
        switch preferredService {
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .none: return "Open"
        }
    }

    // MARK: - Direct links (same service as feed row)

    private static func directURL(
        for entry: FriendNowPlaying,
        service: AppUser.FeedMusicService
    ) -> URL? {
        guard let id = entry.sourceTrackID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            return nil
        }
        switch service {
        case .spotify:
            return URL(string: "https://open.spotify.com/track/\(id)")
        case .appleMusic:
            return URL(string: "https://music.apple.com/song/id\(id)")
        }
    }

    // MARK: - Cross-service resolution

    private static func resolveAppleMusicURL(for entry: FriendNowPlaying) async -> URL? {
        if entry.musicSource == .appleMusic,
           let url = directURL(for: entry, service: .appleMusic) {
            return url
        }

        if let song = await searchAppleMusicSong(for: entry),
           let id = song.id.rawValue.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            return URL(string: "https://music.apple.com/song/id\(id)")
        }
        return nil
    }

    private static func resolveSpotifyURL(for entry: FriendNowPlaying) async -> URL? {
        if entry.musicSource == .spotify,
           let url = directURL(for: entry, service: .spotify) {
            return url
        }

        let query = "\(entry.songTitle) \(entry.artistName)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        do {
            let results = try await API.shared.searchSongs(query: query)
            let artistLower = entry.artistName.lowercased()
            let titleLower = entry.songTitle.lowercased()
            let match = results.first { song in
                let artistMatch = song.artist.lowercased().contains(artistLower)
                    || artistLower.contains(song.artist.lowercased())
                let titleMatch = song.name.lowercased().contains(titleLower)
                    || titleLower.contains(song.name.lowercased())
                return artistMatch && titleMatch
            } ?? results.first
            guard let id = match?.spotify_id.nilIfEmpty else { return nil }
            return URL(string: "https://open.spotify.com/track/\(id)")
        } catch {
            print("[FeedMusicLinks] Spotify song search failed: \(error)")
            return nil
        }
    }

    private static func searchAppleMusicSong(for entry: FriendNowPlaying) async -> MusicKit.Song? {
        if let isrc = entry.isrc?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            if let match = await catalogSearch(term: isrc, isrc: isrc, title: entry.songTitle, artist: entry.artistName) {
                return match
            }
        }
        let term = "\(entry.songTitle) \(entry.artistName)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        return await catalogSearch(term: term, isrc: entry.isrc, title: entry.songTitle, artist: entry.artistName)
    }

    private static func catalogSearch(
        term: String,
        isrc: String?,
        title: String,
        artist: String
    ) async -> MusicKit.Song? {
        var request = MusicCatalogSearchRequest(term: term, types: [MusicKit.Song.self])
        request.limit = 15
        do {
            let response = try await request.response()
            let songs = response.songs
            if let isrc = isrc?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty {
                if let exact = songs.first(where: { $0.isrc?.uppercased() == isrc }) {
                    return exact
                }
            }
            let titleLower = title.lowercased()
            let artistLower = artist.lowercased()
            if let fuzzy = songs.first(where: { song in
                let t = song.title.lowercased()
                let a = song.artistName.lowercased()
                let titleMatch = t.contains(titleLower) || titleLower.contains(t)
                let artistMatch = a.contains(artistLower) || artistLower.contains(a)
                return titleMatch && artistMatch
            }) {
                return fuzzy
            }
            return songs.first
        } catch {
            print("[FeedMusicLinks] Apple Music catalog search failed: \(error)")
            return nil
        }
    }

    /// Resolves a 30s preview clip via Apple Music catalog search (ISRC, then title/artist).
    /// Used when the friend's provider has no preview URL (common on Spotify).
    static func resolveAppleMusicPreviewURL(for entry: FriendNowPlaying) async -> String? {
        guard let song = await searchAppleMusicSong(for: entry) else { return nil }
        return song.previewAssets?.first?.url?.absoluteString
    }

    static func canPreview(entry: FriendNowPlaying) -> Bool {
        if let url = entry.previewURL,
           !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           URL(string: url) != nil {
            return true
        }
        if let trackID = entry.sourceTrackID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trackID.isEmpty,
           entry.musicSource != nil {
            return true
        }
        let title = entry.songTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = entry.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && !artist.isEmpty
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
