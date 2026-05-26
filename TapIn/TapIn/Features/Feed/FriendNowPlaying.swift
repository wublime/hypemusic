import Foundation

/// UI model for a Tap In feed row (live now-playing from the backend).
struct FriendNowPlaying: Identifiable, Equatable {
    enum PlaybackState: String, Equatable {
        case live
        case history
        case idle
    }

    let id: String
    var username: String
    var songTitle: String
    var artistName: String
    /// Album / track artwork URL from the API (`https://` or device-local `musicKit://`).
    var artworkURL: String
    var avatarURL: String?
    var isPlaying: Bool
    var progressMs: Int?
    var durationMs: Int?
    var progressSnapshotMs: Int64?
    /// Which service supplied this row (`spotify` / `apple_music`).
    var musicSource: AppUser.FeedMusicService?
    /// Provider-native track id (Spotify track id or Apple Music catalog id).
    var sourceTrackID: String?
    var spotifyAlbumId: String?
    var isrc: String?
    var previewURL: String?
    var albumTitle: String?
    var playbackState: PlaybackState
    var lastListenedAt: Date?
    var isAppActive: Bool

    var isLiveNow: Bool {
        playbackState == .live && (isPlaying || isAppActive)
    }

    /// Smooth progress ring: extrapolates from snapshot when live and playing.
    func progressFraction(at date: Date) -> Double? {
        guard playbackState == .live,
              let d = durationMs, d > 0,
              let snap = progressSnapshotMs,
              let p0 = progressMs else { return nil }
        let snapDate = Date(timeIntervalSince1970: Double(snap) / 1000.0)
        let deltaMs = isPlaying ? Int(date.timeIntervalSince(snapDate) * 1000) : 0
        let pos = min(d, max(0, p0 + deltaMs))
        return Double(pos) / Double(d)
    }

    var showsProgressRing: Bool {
        playbackState == .live && isPlaying && (durationMs ?? 0) > 0
    }

    var resolvedArtworkURL: String? {
        let trimmed = artworkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Badge under the username (Now playing / Active now / Last listened …).
    var statusLabel: String? {
        switch playbackState {
        case .live:
            if musicSource == .appleMusic, isAppActive {
                return "Active now"
            }
            if musicSource == .spotify, isPlaying {
                return "Now playing"
            }
            if isPlaying {
                return "Now playing"
            }
            return nil
        case .history:
            if let text = lastListenedRelativeText {
                return "Last listened · \(text)"
            }
            return "Last listened"
        case .idle:
            return nil
        }
    }

    var statusShowsLiveDot: Bool {
        playbackState == .live && (isAppActive || isPlaying)
    }

    private var lastListenedRelativeText: String? {
        guard let date = lastListenedAt else { return nil }
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h ago" }
        return "\(hours / 24)d ago"
    }

    /// Sort rank for feed ordering (lower = higher in feed).
    var feedSortRank: Int {
        switch playbackState {
        case .live where isPlaying: return 0
        case .live: return 1
        case .history: return 2
        case .idle: return 3
        }
    }
}

extension FriendNowPlaying {
    init(dto: FriendNowPlayingDTO) {
        id = dto.user_id
        username = dto.username
        songTitle = dto.song_title
        artistName = dto.artist_name
        artworkURL = dto.artwork_url
        avatarURL = dto.avatar_url
        isPlaying = dto.is_playing
        progressMs = dto.progress_ms
        durationMs = dto.duration_ms
        progressSnapshotMs = dto.progress_snapshot_ms
        musicSource = dto.music_source.flatMap { AppUser.FeedMusicService(rawValue: $0) }
        sourceTrackID = dto.source_track_id
        spotifyAlbumId = dto.spotify_album_id
        isrc = dto.isrc
        previewURL = dto.preview_url
        albumTitle = dto.album_title
        playbackState = PlaybackState(rawValue: dto.playback_state ?? "") ?? .idle
        lastListenedAt = Self.parseISO8601(dto.last_listened_at) ?? Self.parseISO8601(dto.updated_at)
        isAppActive = dto.is_app_active ?? false
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: raw) { return d }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}

#if DEBUG
extension FriendNowPlaying {
    static let previewPlaying = FriendNowPlaying(
        id: "preview-user",
        username: "@you",
        songTitle: "FE!N",
        artistName: "Travis Scott",
        artworkURL: "https://picsum.photos/seed/tapinpreview/600/600",
        avatarURL: nil,
        isPlaying: true,
        progressMs: 45_000,
        durationMs: 220_000,
        progressSnapshotMs: Int64(Date().timeIntervalSince1970 * 1000),
        musicSource: .spotify,
        sourceTrackID: "preview-track-id",
        spotifyAlbumId: "preview-album-id",
        isrc: "USUM72210414",
        previewURL: nil,
        albumTitle: "UTOPIA",
        playbackState: .live,
        lastListenedAt: nil,
        isAppActive: true
    )

    static let previewHistory = FriendNowPlaying(
        id: "preview-friend",
        username: "@friend",
        songTitle: "Efecto",
        artistName: "Bad Bunny",
        artworkURL: "https://picsum.photos/seed/tapinhistory/600/600",
        avatarURL: nil,
        isPlaying: false,
        progressMs: 0,
        durationMs: 213_000,
        progressSnapshotMs: Int64(Date().timeIntervalSince1970 * 1000),
        musicSource: .appleMusic,
        sourceTrackID: "1622045954",
        spotifyAlbumId: nil,
        isrc: nil,
        previewURL: nil,
        albumTitle: "Un Verano Sin Ti",
        playbackState: .history,
        lastListenedAt: Date().addingTimeInterval(-12 * 60),
        isAppActive: false
    )
}
#endif
