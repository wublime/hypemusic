
import Foundation
internal import Combine

// MARK: - Configuration

enum APIConfig {
    /// Read from Info.plist (`APIBaseURL`). Must be reachable from wherever the app runs:
    /// simulator → `http://127.0.0.1:8000`; physical device → `http://<your-mac-lan-ip>:8000`,
    /// or a deployed HTTPS host.
    static let baseURL: URL = Self.resolveAPIBaseURL()

    #if targetEnvironment(simulator)
    static let isSimulator = true
    #else
    static let isSimulator = false
    #endif

    /// Spotify configuration. Replace the client ID in your config before shipping;
    /// the redirect URI must match what's registered in the Spotify dashboard AND
    /// what's listed under `CFBundleURLTypes` in `Info.plist`.
    static let spotifyClientID = "ee492ad025c34c1bae0ccf5975d17a78"
    static let spotifyRedirectURI = "tap-in-login://callback"
    static let spotifyScopes = "user-read-currently-playing user-read-recently-played user-read-playback-state"

    /// iOS OAuth client ID from Google Cloud Console. Also set `GOOGLE_CLIENT_ID` on the backend.
    static let googleClientID: String = {
        let key = "GoogleClientID"
        if let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }()

    private static func resolveAPIBaseURL() -> URL {
        let key = "APIBaseURL"
        if let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String,
           let url = Self.normalizedHTTPURL(raw) {
            return url
        }
        #if targetEnvironment(simulator)
        return URL(string: "http://127.0.0.1:8000")!
        #else
        print(
            "[APIConfig] Missing or invalid \(key) in Info.plist. " +
                "Set it to http://<your-mac-ip>:8000 so a device can reach your local API."
        )
        return URL(string: "http://127.0.0.1:8000")!
        #endif
    }

    private static func normalizedHTTPURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, let url = URL(string: s), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        guard scheme == "http" || scheme == "https" else { return nil }
        return url
    }
}

// MARK: - DTOs

/// Matches `/releases` JSON keys (aligned with Postgres column names).
struct ReleaseResponse: Codable, Identifiable {
    var id: String {
        apple_music_album_id
            ?? spotify_album_id
            ?? "\(title)-\(artist)-\(release_date ?? "")"
    }
    let title: String
    let artist: String
    let artwork_url: String
    let hype_count: Int
    /// `yyyy-MM-dd` (Eastern drop is midnight on this calendar day in New York).
    let release_date: String?
    let status: String
    let countdown: String
    let apple_music_album_id: String?
    let apple_music_url: String?
    let spotify_album_id: String?
    let spotify_url: String?

    var catalogLinks: CatalogAlbumLinks {
        CatalogAlbumLinks(
            appleMusicAlbumId: apple_music_album_id,
            appleMusicURL: apple_music_url,
            spotifyAlbumId: spotify_album_id,
            spotifyURL: spotify_url
        )
    }
}

struct FriendNowPlayingDTO: Codable {
    let user_id: String
    let username: String
    let song_title: String
    let artist_name: String
    let artwork_url: String
    let is_playing: Bool
    let updated_at: String
    let progress_ms: Int?
    let duration_ms: Int?
    let progress_snapshot_ms: Int64?
    /// `spotify` or `apple_music` when the row is backed by a linked service.
    let music_source: String?
    let source_track_id: String?
    let isrc: String?
    let preview_url: String?
    let album_title: String?
    let avatar_url: String?
    let spotify_album_id: String?
    /// `live`, `history`, or `idle`
    let playback_state: String?
    let last_listened_at: String?
    let is_app_active: Bool?
}

struct PresenceResponse: Codable {
    let ok: Bool
}

struct AppUser: Codable, Equatable {
    let id: String
    let email: String?
    let username: String?
    let avatar_url: String?
    let favorite_genres: [String]
    let onboarding_complete: Bool
    let spotify_connected: Bool
    let apple_music_connected: Bool
    let primary_music_service: String?
}

struct AppleAuthRequest: Codable {
    let identity_token: String
    let nonce: String?
    let email: String?
}

struct GoogleAuthRequest: Codable {
    let identity_token: String
    let email: String?
}

struct AppleAuthResponse: Codable {
    let access_token: String
    let user: AppUser
}

struct UpdateUserRequest: Codable {
    var username: String?
    var favorite_genres: [String]?
    var onboarding_complete: Bool?
    var primary_music_service: String?
}

struct TrackPreviewResponse: Codable {
    let preview_url: String?
}

struct CheckUsernameResponse: Codable {
    let available: Bool
}

/// `GET /users/search` — find people by username prefix.
struct UserSearchResult: Codable, Identifiable, Equatable {
    let id: String
    let username: String
    let avatar_url: String?
    /// `none`, `pending_outgoing`, `pending_incoming`, or `friends`
    let friendship_status: String
}

struct FriendRequestDTO: Codable, Identifiable, Equatable {
    let id: Int
    let requester_id: String
    let requester_username: String?
    let requester_avatar_url: String?
    let created_at: String
    let status: String
}

enum AlertType: String, Codable, CaseIterable {
    case artistRelease = "artist_release"
    case socialLike = "social_like"
    case socialComment = "social_comment"
}

struct AlertDTO: Codable, Identifiable, Equatable {
    let id: String
    let type: String
    let created_at: String
    let read_at: String?
    let title: String
    let body: String
    let artwork_url: String?
    let actor_user_id: String?
    let actor_username: String?
    let actor_avatar_url: String?
    let review_id: Int?
    let comment_id: Int?
    let spotify_artist_id: String?
    let spotify_album_id: String?
    let apple_music_album_id: String?
    let release_date: String?
    let spotify_url: String?
    let apple_music_url: String?

    var resolvedType: AlertType? {
        AlertType(rawValue: type)
    }

    var isUnread: Bool {
        guard let read_at else { return true }
        return read_at.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct AlertsReadAllBody: Codable {
    let type: String?
}

struct AlertsReadAllResponse: Codable {
    let marked_read: Int
}

struct FriendDTO: Codable, Identifiable, Equatable {
    let id: String
    let username: String
    let avatar_url: String?
}

struct FriendRequestCreateBody: Codable {
    let username: String
}

struct FriendRequestActionResponse: Codable {
    let ok: Bool
    let status: String
}

struct SpotifyExchangeRequest: Codable {
    let code: String
    let code_verifier: String
    let redirect_uri: String
}

struct SpotifyExchangeResponse: Codable {
    let connected: Bool
}

struct AppleMusicDeveloperTokenResponse: Codable {
    let token: String
}

struct AppleMusicConnectRequest: Codable {
    let music_user_token: String
}

struct AppleMusicConnectResponse: Codable {
    let connected: Bool
}

struct ListeningUpdateResponse: Codable {
    let ok: Bool
}

struct DropRequestCreateBody: Codable {
    let album_title: String
    let artist_name: String
    let note: String?
}

struct DropRequestCreatedResponse: Codable {
    let id: Int
    let message: String
}

enum ReviewKind: String, Codable {
    case album
    case song
}

struct ReviewDTO: Codable {
    let id: Int
    let user_id: String
    let username: String?
    let avatar_url: String?
    let review_kind: String?
    let spotify_album_id: String
    let spotify_track_id: String?
    let album_title: String
    let parent_album_title: String?
    let artist_name: String
    let image_url: String?
    let release_date: String
    let score: Double
    let body: String
    let created_at: String
    let like_count: Int
    let comment_count: Int
    let viewer_liked: Bool

    var resolvedKind: ReviewKind {
        ReviewKind(rawValue: review_kind ?? "") ?? .album
    }
}

struct ReviewLikeResponse: Codable {
    let review_id: Int
    let liked: Bool
    let like_count: Int
}

struct ReviewCommentDTO: Codable, Identifiable, Equatable {
    let id: Int
    let review_id: Int
    let user_id: String
    let username: String?
    let parent_id: Int?
    let body: String
    let created_at: String
    let updated_at: String
    let is_own: Bool
}

struct ReviewCommentCreateBody: Codable {
    let body: String
    let parent_id: Int?
}

struct ReviewCommentUpdateBody: Codable {
    let body: String
}

struct ReviewCreateBody: Codable {
    let review_kind: String
    let spotify_album_id: String
    let spotify_track_id: String?
    let album_title: String
    let parent_album_title: String?
    let artist_name: String
    let image_url: String?
    let release_date: String
    let score: Double
    let body: String

    static func album(
        album: Album,
        score: Double,
        body: String
    ) -> ReviewCreateBody {
        ReviewCreateBody(
            review_kind: ReviewKind.album.rawValue,
            spotify_album_id: album.spotify_id,
            spotify_track_id: nil,
            album_title: album.name,
            parent_album_title: nil,
            artist_name: album.artist,
            image_url: album.image_url,
            release_date: album.release_date,
            score: score,
            body: body
        )
    }

    static func song(
        song: Song,
        score: Double,
        body: String
    ) -> ReviewCreateBody {
        let albumId = song.spotify_album_id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ReviewCreateBody(
            review_kind: ReviewKind.song.rawValue,
            spotify_album_id: albumId,
            spotify_track_id: song.spotify_id,
            album_title: song.name,
            parent_album_title: song.shouldShowParentAlbumContext ? song.album : nil,
            artist_name: song.artist,
            image_url: song.image_url,
            release_date: song.release_date,
            score: score,
            body: body
        )
    }
}

/// Matches `/api/search/albums` JSON. Keyed off `spotify_id` so SwiftUI
/// `ForEach` / `Identifiable` works without us inventing a UUID per row.
struct Album: Codable, Identifiable, Equatable, Hashable {
    let name: String
    let artist: String
    let release_date: String
    let spotify_id: String
    let image_url: String?

    var id: String { spotify_id }

    /// Spotify `release_date` is one of `YYYY`, `YYYY-MM`, or `YYYY-MM-DD`
    /// depending on the album's `release_date_precision`. We only need the
    /// year for the card UI.
    var releaseYear: String {
        String(release_date.prefix(4))
    }
}

/// Track row on `/api/albums/{spotify_id}`.
struct AlbumTrack: Codable, Identifiable, Equatable {
    let track_number: Int
    let name: String
    let duration_ms: Int

    var id: String { "\(track_number)-\(name)" }

    var formattedDuration: String {
        let totalSeconds = duration_ms / 1000
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// TapIn aggregate stats for an album on the detail sheet.
struct AlbumStats: Codable, Equatable {
    let average_score: Double?
    let review_count: Int
}

/// Matches `GET /api/albums/{spotify_id}`.
struct AlbumDetail: Codable, Equatable {
    let name: String
    let artist: String
    let release_date: String
    let spotify_id: String
    let image_url: String?
    let artist_spotify_id: String?
    let apple_music_album_id: String?
    let apple_music_url: String?
    let spotify_album_id: String?
    let spotify_url: String?
    let tracks: [AlbumTrack]
    let stats: AlbumStats

    var releaseYear: String {
        String(release_date.prefix(4))
    }

    var catalogLinks: CatalogAlbumLinks {
        CatalogAlbumLinks(detail: self)
    }
}

/// Matches `/api/search/artists` JSON.
struct Artist: Codable, Identifiable, Equatable, Hashable {
    let name: String
    let spotify_id: String
    let image_url: String?
    let genres: [String]
    let follower_count: Int?

    var id: String { spotify_id }

    /// `1,234,567` style number for the row subtitle. Avoids a full
    /// `NumberFormatter` instance — search results render at 60fps and we
    /// don't want to allocate per cell.
    var formattedFollowers: String? {
        guard let count = follower_count else { return nil }
        if count >= 1_000_000 {
            return String(format: "%.1fM followers", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fK followers", Double(count) / 1_000)
        }
        return "\(count) followers"
    }
}

/// Album row on the artist detail page (catalog + TapIn stats).
struct ArtistAlbum: Codable, Equatable, Identifiable {
    let name: String
    let artist: String
    let release_date: String
    let spotify_id: String
    let image_url: String?
    let stats: AlbumStats

    var id: String { spotify_id }

    var releaseYear: String { String(release_date.prefix(4)) }

    var asAlbum: Album {
        Album(
            name: name,
            artist: artist,
            release_date: release_date,
            spotify_id: spotify_id,
            image_url: image_url
        )
    }
}

/// Matches `GET /api/artists/{spotify_id}`.
struct ArtistDetail: Codable, Equatable {
    let name: String
    let spotify_id: String
    let image_url: String?
    let genres: [String]
    let follower_count: Int?
    let popularity: Int?
    let popular_albums: [ArtistAlbum]
    let is_following: Bool
    let is_favorite: Bool
}

/// Favorite artist row for profile (`GET /users/me/favorite-artists`).
struct FavoriteArtist: Codable, Identifiable, Equatable, Hashable {
    let spotify_id: String
    let name: String
    let image_url: String?

    var id: String { spotify_id }

    var asArtist: Artist {
        Artist(
            name: name,
            spotify_id: spotify_id,
            image_url: image_url,
            genres: [],
            follower_count: nil
        )
    }
}

private struct ArtistPreferenceBody: Codable {
    let name: String
    let image_url: String?
}

/// Matches `/api/search/songs` JSON. Spotify calls these "tracks"; we
/// expose them as "songs" to match the Apple Music vocabulary used in our UI.
struct Song: Codable, Identifiable, Equatable, Hashable {
    let name: String
    let artist: String
    let album: String
    let release_date: String
    let spotify_id: String
    /// Parent release id from Spotify (`album.id` on the track).
    let spotify_album_id: String?
    let image_url: String?
    let preview_url: String?
    let duration_ms: Int

    var id: String { spotify_id }

    /// `mm:ss` formatting for row subtitle.
    var formattedDuration: String {
        let totalSeconds = duration_ms / 1000
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    var releaseYear: String {
        String(release_date.prefix(4))
    }

    /// Whether UI should show a parent album (hide for singles and same-title releases).
    var shouldShowParentAlbumContext: Bool {
        let albumName = album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !albumName.isEmpty else { return false }
        let trackName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if albumName.caseInsensitiveCompare(trackName) == .orderedSame {
            return false
        }
        let lower = albumName.lowercased()
        if lower.hasSuffix("- single") || lower.hasSuffix("(single)") {
            return false
        }
        if lower.contains(" single"), !lower.contains("album") {
            return false
        }
        if lower.hasPrefix(trackName.lowercased()) {
            let suffix = String(lower.dropFirst(trackName.count)).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—:·")))
            if suffix.isEmpty || suffix == "single" {
                return false
            }
        }
        return true
    }
}

/// Spotify catalog track from search/API. Use this name in files that `import MusicKit`
/// so `Song` is not confused with `MusicKit.Song`.
typealias SpotifyTrack = Song

// MARK: - Errors

enum APIError: Error, LocalizedError {
    case badStatus(Int, String)
    case decoding(Error)
    case transport(Error)
    case unauthorized(String)

    var errorDescription: String? {
        switch self {
        case .badStatus(let code, let body): return Self.friendlyHTTPMessage(code: code, body: body)
        case .decoding(let e): return "Decoding error: \(e)"
        case .transport(let e): return "Transport error: \(e)"
        case .unauthorized(let body): return Self.friendlyHTTPMessage(code: 401, body: body)
        }
    }

    private static func friendlyHTTPMessage(code: Int, body: String) -> String {
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = json["detail"] as? String {
            return detail
        }
        return "HTTP \(code): \(body)"
    }
}

// MARK: - API client

/// All authenticated and unauthenticated API calls funnel through here.
/// Routing through one helper keeps `Authorization` header injection consistent.
struct API {
    static let shared = API()

    private let session: URLSession = .shared
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        return d
    }()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        return e
    }()

    // MARK: Unauthenticated

    func appleAuth(identityToken: String, email: String?, nonce: String? = nil) async throws -> AppleAuthResponse {
        let body = AppleAuthRequest(identity_token: identityToken, nonce: nonce, email: email)
        return try await request(
            method: "POST",
            path: "/auth/apple",
            token: nil,
            body: body
        )
    }

    func googleAuth(identityToken: String, email: String?) async throws -> AppleAuthResponse {
        let body = GoogleAuthRequest(identity_token: identityToken, email: email)
        return try await request(
            method: "POST",
            path: "/auth/google",
            token: nil,
            body: body
        )
    }

    /// Local backend only (`DEV_AUTH_ENABLED=1`). Used in the simulator when Apple token
    /// verification is not configured yet.
    func devAuth(email: String? = nil) async throws -> AppleAuthResponse {
        struct DevAuthRequest: Codable { let email: String? }
        return try await request(
            method: "POST",
            path: "/auth/dev",
            token: nil,
            body: DevAuthRequest(email: email)
        )
    }

    func checkUsername(_ candidate: String) async throws -> Bool {
        var components = URLComponents(url: APIConfig.baseURL.appendingPathComponent("/users/check-username"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "q", value: candidate)]
        let url = components.url!
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        let response: CheckUsernameResponse = try await send(req)
        return response.available
    }

    /// Hits `/api/search/albums?query=…` which proxies Spotify's search.
    /// Backend handles the Spotify auth and shape simplification, so the
    /// client only needs to know about `Album`.
    func searchAlbums(query: String) async throws -> [Album] {
        try await searchEntity(path: "/api/search/albums", query: query)
    }

    /// `GET /api/albums/{spotify_id}` — Spotify album, tracks, TapIn stats.
    func fetchAlbumDetail(spotifyId: String) async throws -> AlbumDetail {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        return try await request(
            method: "GET",
            path: "/api/albums/\(encoded)",
            token: nil,
            body: Optional<EmptyBody>.none
        )
    }

    /// `GET /api/tracks/{spotify_id}` — Spotify track metadata.
    func fetchTrackDetail(spotifyId: String) async throws -> Song {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        return try await request(
            method: "GET",
            path: "/api/tracks/\(encoded)",
            token: nil,
            body: Optional<EmptyBody>.none
        )
    }

    /// Hits `/api/search/artists?query=…`.
    func searchArtists(query: String) async throws -> [Artist] {
        try await searchEntity(path: "/api/search/artists", query: query)
    }

    /// `GET /api/artists/{spotify_id}` — artist page with albums and TapIn scores.
    func fetchArtistDetail(spotifyId: String, token: String?) async throws -> ArtistDetail {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        return try await request(
            method: "GET",
            path: "/api/artists/\(encoded)",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func followArtist(spotifyId: String, token: String, name: String, imageUrl: String?) async throws {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        let body = ArtistPreferenceBody(name: name, image_url: imageUrl)
        try await requestNoContent(
            method: "PUT",
            path: "/api/artists/\(encoded)/follow",
            token: token,
            body: body
        )
    }

    func unfollowArtist(spotifyId: String, token: String) async throws {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        try await requestNoContent(
            method: "DELETE",
            path: "/api/artists/\(encoded)/follow",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func favoriteArtist(spotifyId: String, token: String, name: String, imageUrl: String?) async throws {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        let body = ArtistPreferenceBody(name: name, image_url: imageUrl)
        try await requestNoContent(
            method: "PUT",
            path: "/api/artists/\(encoded)/favorite",
            token: token,
            body: body
        )
    }

    func unfavoriteArtist(spotifyId: String, token: String) async throws {
        let encoded = spotifyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spotifyId
        try await requestNoContent(
            method: "DELETE",
            path: "/api/artists/\(encoded)/favorite",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func fetchFavoriteArtists(token: String) async throws -> [FavoriteArtist] {
        try await request(
            method: "GET",
            path: "/users/me/favorite-artists",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func fetchFollowedArtists(token: String) async throws -> [FavoriteArtist] {
        try await request(
            method: "GET",
            path: "/users/me/followed-artists",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    /// Hits `/api/search/songs?query=…`.
    func searchSongs(query: String) async throws -> [Song] {
        try await searchEntity(path: "/api/search/songs", query: query)
    }

    /// `GET /api/catalog/track-preview` — Spotify 30s preview URL for a catalog track id.
    func fetchTrackPreview(musicSource: String, trackId: String) async throws -> String? {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/api/catalog/track-preview"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "music_source", value: musicSource),
            URLQueryItem(name: "track_id", value: trackId),
        ]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        let response: TrackPreviewResponse = try await send(req)
        guard let url = response.preview_url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !url.isEmpty else {
            return nil
        }
        return url
    }

    func searchUsers(token: String, query: String) async throws -> [UserSearchResult] {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/users/search"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    func sendFriendRequest(token: String, username: String) async throws -> FriendRequestDTO {
        let body = FriendRequestCreateBody(username: username)
        return try await request(
            method: "POST",
            path: "/friends/requests",
            token: token,
            body: body
        )
    }

    func fetchIncomingFriendRequests(token: String) async throws -> [FriendRequestDTO] {
        try await request(
            method: "GET",
            path: "/friends/requests/incoming",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func fetchFriends(token: String) async throws -> [FriendDTO] {
        try await request(
            method: "GET",
            path: "/friends",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func acceptFriendRequest(token: String, requestId: Int) async throws -> FriendRequestActionResponse {
        try await request(
            method: "POST",
            path: "/friends/requests/\(requestId)/accept",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func declineFriendRequest(token: String, requestId: Int) async throws -> FriendRequestActionResponse {
        try await request(
            method: "POST",
            path: "/friends/requests/\(requestId)/decline",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func fetchAlerts(
        token: String,
        types: [AlertType]? = nil,
        unreadOnly: Bool = false,
        limit: Int = 50
    ) async throws -> [AlertDTO] {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/users/me/alerts"),
            resolvingAgainstBaseURL: false
        )!
        var query: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let types, !types.isEmpty {
            query.append(URLQueryItem(name: "type", value: types.map(\.rawValue).joined(separator: ",")))
        }
        if unreadOnly {
            query.append(URLQueryItem(name: "unread_only", value: "true"))
        }
        components.queryItems = query
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    func markAlertRead(token: String, alertId: String) async throws -> AlertDTO {
        try await request(
            method: "PATCH",
            path: "/users/me/alerts/\(alertId)/read",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func markAllAlertsRead(token: String, type: AlertType? = nil) async throws -> AlertsReadAllResponse {
        let body = AlertsReadAllBody(type: type?.rawValue)
        return try await request(
            method: "POST",
            path: "/users/me/alerts/read-all",
            token: token,
            body: body
        )
    }

    /// Shared GET helper for the three search endpoints. Centralised so we
    /// only have one place to add caching, auth, telemetry, etc. later.
    private func searchEntity<R: Decodable>(path: String, query: String) async throws -> [R] {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components.url else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        return try await send(req)
    }

    // MARK: Authenticated

    func fetchMe(token: String) async throws -> AppUser {
        try await request(method: "GET", path: "/users/me", token: token, body: Optional<EmptyBody>.none)
    }

    func updateMe(token: String, body: UpdateUserRequest) async throws -> AppUser {
        try await request(method: "PATCH", path: "/users/me", token: token, body: body)
    }

    func uploadAvatar(token: String, jpegData: Data) async throws -> AppUser {
        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: APIConfig.baseURL.appendingPathComponent("/users/me/avatar"))
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"avatar.jpg\"\r\n")
        body.append("Content-Type: image/jpeg\r\n\r\n")
        body.append(jpegData)
        body.append("\r\n--\(boundary)--\r\n")
        req.httpBody = body
        return try await send(req)
    }

    func deleteAvatar(token: String) async throws -> AppUser {
        try await request(
            method: "DELETE",
            path: "/users/me/avatar",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func exchangeSpotify(token: String, code: String, verifier: String, redirectURI: String) async throws -> SpotifyExchangeResponse {
        let body = SpotifyExchangeRequest(code: code, code_verifier: verifier, redirect_uri: redirectURI)
        return try await request(
            method: "POST",
            path: "/auth/spotify/exchange",
            token: token,
            body: body
        )
    }

    func fetchAppleMusicDeveloperToken(token: String) async throws -> String {
        let response: AppleMusicDeveloperTokenResponse = try await request(
            method: "GET",
            path: "/auth/apple-music/developer-token",
            token: token,
            body: Optional<EmptyBody>.none
        )
        return response.token
    }

    func connectAppleMusic(token: String, musicUserToken: String) async throws -> AppleMusicConnectResponse {
        let body = AppleMusicConnectRequest(music_user_token: musicUserToken)
        return try await request(
            method: "POST",
            path: "/auth/apple-music/connect",
            token: token,
            body: body
        )
    }

    func postListeningSnapshot(token: String, body: ListeningSnapshotPayload) async throws {
        let _: ListeningUpdateResponse = try await request(
            method: "POST",
            path: "/users/me/listening",
            token: token,
            body: body
        )
    }

    func postPresence(token: String) async throws {
        let _: PresenceResponse = try await request(
            method: "POST",
            path: "/users/me/presence",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func fetchReviews(limit: Int = 50, token: String? = nil) async throws -> [ReviewDTO] {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/reviews"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return try await send(req)
    }

    func fetchFriendsReviews(token: String, limit: Int = 50) async throws -> [ReviewDTO] {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/reviews/friends"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    func toggleReviewLike(token: String, reviewId: Int) async throws -> ReviewLikeResponse {
        try await request(
            method: "POST",
            path: "/reviews/\(reviewId)/like",
            token: token,
            body: EmptyBody()
        )
    }

    func fetchReviewComments(token: String, reviewId: Int) async throws -> [ReviewCommentDTO] {
        try await request(
            method: "GET",
            path: "/reviews/\(reviewId)/comments",
            token: token,
            body: Optional<EmptyBody>.none
        )
    }

    func createReviewComment(
        token: String,
        reviewId: Int,
        body: String,
        parentId: Int? = nil
    ) async throws -> ReviewCommentDTO {
        let payload = ReviewCommentCreateBody(body: body, parent_id: parentId)
        return try await request(
            method: "POST",
            path: "/reviews/\(reviewId)/comments",
            token: token,
            body: payload
        )
    }

    func updateReviewComment(token: String, commentId: Int, body: String) async throws -> ReviewCommentDTO {
        try await request(
            method: "PATCH",
            path: "/reviews/comments/\(commentId)",
            token: token,
            body: ReviewCommentUpdateBody(body: body)
        )
    }

    func deleteReviewComment(token: String, commentId: Int) async throws {
        let url = APIConfig.baseURL.appendingPathComponent("/reviews/comments/\(commentId)")
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.badStatus(-1, "non-HTTP response")
        }
        guard http.statusCode == 204 || (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw APIError.badStatus(http.statusCode, body)
        }
    }

    func fetchMyReviews(token: String, limit: Int = 50) async throws -> [ReviewDTO] {
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/reviews/me"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(req)
    }

    func createReview(token: String, body: ReviewCreateBody) async throws -> ReviewDTO {
        try await request(method: "POST", path: "/reviews", token: token, body: body)
    }

    func submitDropRequest(
        token: String,
        albumTitle: String,
        artistName: String,
        note: String?
    ) async throws -> DropRequestCreatedResponse {
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = DropRequestCreateBody(
            album_title: albumTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            artist_name: artistName.trimmingCharacters(in: .whitespacesAndNewlines),
            note: (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        )
        return try await request(
            method: "POST",
            path: "/releases/drop-requests",
            token: token,
            body: body
        )
    }

    // MARK: Lower-level helpers

    private struct EmptyBody: Codable {}

    private func request<R: Decodable, B: Encodable>(
        method: String,
        path: String,
        token: String?,
        body: B?
    ) async throws -> R {
        let url = APIConfig.baseURL.appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try encoder.encode(body)
        }
        return try await send(req)
    }

    private func requestNoContent<B: Encodable>(
        method: String,
        path: String,
        token: String?,
        body: B?
    ) async throws {
        let url = APIConfig.baseURL.appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try encoder.encode(body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.badStatus(-1, "non-HTTP response")
        }
        guard http.statusCode == 204 || (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 401 {
                throw APIError.unauthorized(bodyText)
            }
            throw APIError.badStatus(http.statusCode, bodyText)
        }
    }

    private func send<R: Decodable>(_ request: URLRequest) async throws -> R {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.badStatus(-1, "non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 401 {
                throw APIError.unauthorized(body)
            }
            throw APIError.badStatus(http.statusCode, body)
        }
        do {
            return try decoder.decode(R.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }
}

private extension Data {
    mutating func append(_ string: String) {
        if let data = string.data(using: .utf8) {
            append(data)
        }
    }
}

// MARK: - View-model used by the existing tab bar

@MainActor
class NetworkManager: ObservableObject {
    @Published var releases: [ReleaseResponse] = []
    @Published var friendFeed: [FriendNowPlaying] = []
    @Published var discoveryReviews: [ReviewPost] = []
    @Published var friendsReviews: [ReviewPost] = []
    @Published var isLoadingReleases = false
    @Published var isLoadingDiscoveryReviews = false
    @Published var isLoadingFriendsReviews = false

    /// Legacy alias for discovery feed consumers.
    var reviews: [ReviewPost] { discoveryReviews }

    func fetchDiscoveryReviews(accessToken: String?) async {
        isLoadingDiscoveryReviews = true
        defer { isLoadingDiscoveryReviews = false }
        do {
            let decoded = try await API.shared.fetchReviews(token: accessToken)
            discoveryReviews = decoded.map { ReviewPost(dto: $0) }
        } catch {
            print("Error fetching discovery reviews: \(error)")
        }
    }

    func fetchFriendsReviews(accessToken: String) async {
        isLoadingFriendsReviews = true
        defer { isLoadingFriendsReviews = false }
        do {
            let decoded = try await API.shared.fetchFriendsReviews(token: accessToken)
            friendsReviews = decoded.map { ReviewPost(dto: $0) }
        } catch {
            print("Error fetching friends reviews: \(error)")
        }
    }

    func fetchAllReviewFeeds(accessToken: String?) async {
        async let discovery: Void = fetchDiscoveryReviews(accessToken: accessToken)
        if let token = accessToken {
            async let friends: Void = fetchFriendsReviews(accessToken: token)
            _ = await (discovery, friends)
        } else {
            await discovery
            friendsReviews = []
        }
    }

    func applyReviewLike(reviewId: String, liked: Bool, likeCount: Int) {
        updateReviewInFeeds(reviewId: reviewId) { post in
            var updated = post
            updated.viewerLiked = liked
            updated.likes = likeCount
            return updated
        }
    }

    func applyReviewCommentCount(reviewId: String, commentCount: Int) {
        updateReviewInFeeds(reviewId: reviewId) { post in
            var updated = post
            updated.comments = commentCount
            return updated
        }
    }

    private func updateReviewInFeeds(reviewId: String, transform: (ReviewPost) -> ReviewPost) {
        if let idx = discoveryReviews.firstIndex(where: { $0.id == reviewId }) {
            discoveryReviews[idx] = transform(discoveryReviews[idx])
        }
        if let idx = friendsReviews.firstIndex(where: { $0.id == reviewId }) {
            friendsReviews[idx] = transform(friendsReviews[idx])
        }
    }

    /// - Parameter scope: `auto`, `popular`, or `following` (matches backend `/releases?scope=`).
    func fetchReleases(accessToken: String? = nil, scope: String = "auto") async {
        isLoadingReleases = true
        defer { isLoadingReleases = false }
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("/releases"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "scope", value: scope)]
        guard let url = components?.url else { return }
        var req = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 60
        )
        req.httpMethod = "GET"
        if let token = accessToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else {
            print("fetchReleases: missing access token; curated/popular fallback only")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse {
                print("fetchReleases: status=\(http.statusCode) scope=\(scope) authed=\(!(accessToken ?? "").isEmpty)")
            }
            let decoded = try JSONDecoder().decode([ReleaseResponse].self, from: data)
            self.releases = decoded
        } catch {
            print("Error fetching releases: \(error)")
        }
    }

    /// Refreshes the now-playing feed every 5s until the task is cancelled (≤ backend stale window).
    func pollFriendFeedWhileSignedIn(accessToken: String?) async {
        await fetchFriendFeed(accessToken: accessToken)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await fetchFriendFeed(accessToken: accessToken)
        }
    }

    /// Heartbeat so friends see Active now while Tap In is open.
    func pollPresenceWhileSignedIn(accessToken: String?) async {
        guard let token = accessToken, !token.isEmpty else { return }
        while !Task.isCancelled {
            do {
                try await API.shared.postPresence(token: token)
            } catch {
                print("[NetworkManager] presence failed: \(error)")
            }
            try? await Task.sleep(nanoseconds: 45_000_000_000)
        }
    }

    func fetchFriendFeed(accessToken: String?) async {
        guard let token = accessToken, !token.isEmpty else {
            friendFeed = []
            return
        }
        var req = URLRequest(url: APIConfig.baseURL.appendingPathComponent("/feed/now-playing"))
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                friendFeed = []
                return
            }
            if http.statusCode == 401 {
                friendFeed = []
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                friendFeed = []
                return
            }
            let decoded = try JSONDecoder().decode([FriendNowPlayingDTO].self, from: data)
            friendFeed = decoded.map { FriendNowPlaying(dto: $0) }
        } catch {
            print("Error fetching friend feed: \(error)")
        }
    }

}
