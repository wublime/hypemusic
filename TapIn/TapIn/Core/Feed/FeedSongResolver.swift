import Foundation

enum FeedSongResolver {
    /// Builds a Spotify-backed `Song` for review from a feed row.
    static func resolveSong(for entry: FriendNowPlaying) async throws -> SpotifyTrack? {
        if entry.musicSource == .spotify,
           let trackID = entry.sourceTrackID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trackID.isEmpty {
            if let detail = try? await API.shared.fetchTrackDetail(spotifyId: trackID) {
                return detail
            }
            return SpotifyTrack(
                name: entry.songTitle,
                artist: entry.artistName,
                album: entry.albumTitle ?? "",
                release_date: "",
                spotify_id: trackID,
                spotify_album_id: entry.spotifyAlbumId,
                image_url: entry.resolvedArtworkURL,
                preview_url: entry.previewURL,
                duration_ms: entry.durationMs ?? 0
            )
        }

        let query = "\(entry.songTitle) \(entry.artistName)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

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

        return match
    }

    static func canReviewSong(entry: FriendNowPlaying) -> Bool {
        entry.playbackState != .idle && !entry.songTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
