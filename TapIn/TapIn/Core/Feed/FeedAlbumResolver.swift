import Foundation

enum FeedAlbumResolver {
    /// Builds an `Album` for the review sheet from feed metadata (Spotify id or search).
    static func resolveAlbum(for entry: FriendNowPlaying) async throws -> Album? {
        if let spotifyId = entry.spotifyAlbumId, !spotifyId.isEmpty {
            let detail = try await API.shared.fetchAlbumDetail(spotifyId: spotifyId)
            return Album(
                name: detail.name,
                artist: detail.artist,
                release_date: detail.release_date,
                spotify_id: detail.spotify_id,
                image_url: detail.image_url ?? entry.resolvedArtworkURL
            )
        }

        let albumPart = entry.albumTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let query: String
        if albumPart.isEmpty {
            query = "\(entry.songTitle) \(entry.artistName)"
        } else {
            query = "\(albumPart) \(entry.artistName)"
        }

        let results = try await API.shared.searchAlbums(query: query)
        let artistLower = entry.artistName.lowercased()
        if let match = results.first(where: { $0.artist.lowercased().contains(artistLower) || artistLower.contains($0.artist.lowercased()) }) {
            return match
        }
        return results.first
    }

    static func canReview(entry: FriendNowPlaying) -> Bool {
        entry.playbackState != .idle && !entry.songTitle.isEmpty
    }
}
