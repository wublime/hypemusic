import Foundation
import MusicKit
import StoreKit

/// Disambiguate from `TapIn.Song` (Spotify search model in MusicData.swift).
private typealias MKSong = MusicKit.Song
private typealias MKArtwork = MusicKit.Artwork

/// MusicKit authorization, user-token exchange with the backend, and now-playing snapshots.
enum AppleMusicConnect {
    enum ConnectError: LocalizedError {
        case notAuthorized
        case missingUserToken
        case notSignedIn

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Apple Music access was not granted. Enable it in Settings → Music."
            case .missingUserToken:
                return "Could not obtain an Apple Music user token. Try again on a device with an active subscription."
            case .notSignedIn:
                return "Sign in to Tap In before connecting Apple Music."
            }
        }
    }

    static func connect(auth: AuthManager) async throws {
        guard let sessionToken = auth.accessToken else {
            throw ConnectError.notSignedIn
        }
        let developerToken = try await API.shared.fetchAppleMusicDeveloperToken(token: sessionToken)
        let status = await MusicAuthorization.request()
        guard status == .authorized else {
            throw ConnectError.notAuthorized
        }
        let userToken = try await requestUserToken(developerToken: developerToken)
        _ = try await API.shared.connectAppleMusic(token: sessionToken, musicUserToken: userToken)
        await auth.refreshMe()
    }

    private static func requestUserToken(developerToken: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            SKCloudServiceController().requestUserToken(forDeveloperToken: developerToken) { token, error in
                if let token, !token.isEmpty {
                    continuation.resume(returning: token)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(throwing: ConnectError.missingUserToken)
                }
            }
        }
    }
}

struct ListeningSnapshotPayload: Encodable {
    let song_title: String
    let artist_name: String
    let artwork_url: String
    let is_playing: Bool
    let progress_ms: Int?
    let duration_ms: Int?
    let progress_snapshot_ms: Int64?
    let source_track_id: String?
    let isrc: String?
    let preview_url: String?
    let album_title: String?
}

/// Reads `SystemMusicPlayer` and POSTs snapshots when Apple Music powers the feed.
@MainActor
final class AppleMusicPlaybackPublisher {
    static let shared = AppleMusicPlaybackPublisher()

    private var loopTask: Task<Void, Never>?

    /// Runs until the caller's task is cancelled (e.g. sign-out or `listeningSyncTaskKey` change).
    /// Foreground-only: iOS does not keep `SystemMusicPlayer` in sync when Tap In is backgrounded.
    func runPublishingLoop(auth: AuthManager) async {
        guard auth.accessToken != nil,
              auth.currentUser?.effectiveFeedService == .appleMusic else {
            return
        }
        while !Task.isCancelled {
            if auth.accessToken == nil || auth.currentUser?.effectiveFeedService != .appleMusic {
                break
            }
            await publishOnce(auth: auth)
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    func startIfNeeded(auth: AuthManager) {
        guard auth.accessToken != nil,
              auth.currentUser?.effectiveFeedService == .appleMusic else {
            stop()
            return
        }
        guard loopTask == nil else { return }
        loopTask = Task {
            await runPublishingLoop(auth: auth)
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    private func publishOnce(auth: AuthManager) async {
        guard auth.currentUser?.effectiveFeedService == .appleMusic,
              let token = auth.accessToken,
              let payload = await buildSnapshot() else { return }
        do {
            try await API.shared.postListeningSnapshot(token: token, body: payload)
        } catch {
            print("[AppleMusicPlaybackPublisher] snapshot failed: \(error)")
        }
    }

    private func buildSnapshot() async -> ListeningSnapshotPayload? {
        let player = SystemMusicPlayer.shared
        let isPlaying = player.state.playbackStatus == .playing
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let progressMs = Int(player.playbackTime * 1000)

        guard let entry = player.queue.currentEntry else {
            if isPlaying {
                return ListeningSnapshotPayload(
                    song_title: "Playing",
                    artist_name: "Apple Music",
                    artwork_url: "",
                    is_playing: true,
                    progress_ms: progressMs,
                    duration_ms: nil,
                    progress_snapshot_ms: nowMs,
                    source_track_id: nil,
                    isrc: nil,
                    preview_url: nil,
                    album_title: nil
                )
            }
            return ListeningSnapshotPayload(
                song_title: "Nothing playing",
                artist_name: "Start a track in Apple Music",
                artwork_url: "",
                is_playing: false,
                progress_ms: 0,
                duration_ms: 0,
                progress_snapshot_ms: nowMs,
                source_track_id: nil,
                isrc: nil,
                preview_url: nil,
                album_title: nil
            )
        }

        switch entry.item {
        case .song(let song):
            let durationMs = song.duration.map { Int($0 * 1000) }
            let artworkURL = await Self.resolveArtworkURL(for: song)
            let catalog = Self.catalogFields(from: song)
            return ListeningSnapshotPayload(
                song_title: song.title,
                artist_name: song.artistName,
                artwork_url: artworkURL,
                is_playing: isPlaying,
                progress_ms: progressMs,
                duration_ms: durationMs,
                progress_snapshot_ms: nowMs,
                source_track_id: catalog.sourceTrackID,
                isrc: catalog.isrc,
                preview_url: catalog.previewURL,
                album_title: catalog.albumTitle
            )
        default:
            return ListeningSnapshotPayload(
                song_title: "Playing",
                artist_name: "Apple Music",
                artwork_url: "",
                is_playing: isPlaying,
                progress_ms: progressMs,
                duration_ms: nil,
                progress_snapshot_ms: nowMs,
                source_track_id: nil,
                isrc: nil,
                preview_url: nil,
                album_title: nil
            )
        }
    }

    private struct TrackCatalogFields {
        var sourceTrackID: String?
        var isrc: String?
        var previewURL: String?
        var albumTitle: String?
    }

    private static func catalogFields(from song: MKSong) -> TrackCatalogFields {
        let previewURL = song.previewAssets?.first?.url?.absoluteString
        return TrackCatalogFields(
            sourceTrackID: song.id.rawValue,
            isrc: song.isrc,
            previewURL: previewURL,
            albumTitle: song.albumTitle
        )
    }

    /// Returns an HTTPS URL when possible so friends on other devices can load feed artwork.
    private static func resolveArtworkURL(for song: MKSong) async -> String {
        if let https = httpsArtworkString(from: song.artwork) {
            return https
        }
        let catalogID = song.id.rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !catalogID.isEmpty, let https = await catalogHTTPSArtwork(catalogID: catalogID) {
            return https
        }
        return ""
    }

    private static func catalogHTTPSArtwork(catalogID: String) async -> String? {
        let id = MusicItemID(catalogID)
        var request = MusicCatalogResourceRequest<MKSong>(matching: \.id, equalTo: id)
        request.limit = 1
        do {
            let response = try await request.response()
            return httpsArtworkString(from: response.items.first?.artwork)
        } catch {
            print("[AppleMusicPlaybackPublisher] catalog artwork lookup failed: \(error)")
            return nil
        }
    }

    private static func httpsArtworkString(from artwork: MKArtwork?) -> String? {
        guard let url = artwork?.url(width: 600, height: 600) else { return nil }
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "https" || scheme == "http" else { return nil }
        return url.absoluteString
    }
}

extension AppUser {
    enum FeedMusicService: String {
        case spotify
        case appleMusic = "apple_music"

        var displayName: String {
            switch self {
            case .spotify: return "Spotify"
            case .appleMusic: return "Apple Music"
            }
        }
    }

    /// Matches backend `effective_music_service` for feed playback.
    var effectiveFeedService: FeedMusicService? {
        let spotify = spotify_connected
        let apple = apple_music_connected
        if !spotify && !apple { return nil }
        if spotify && !apple { return .spotify }
        if apple && !spotify { return .appleMusic }
        guard let pref = primary_music_service else { return nil }
        return FeedMusicService(rawValue: pref)
    }

    /// Preferred app for opening albums/tracks (Profile setting, else connected service).
    var preferredMusicService: FeedMusicService {
        if let pref = primary_music_service,
           let service = FeedMusicService(rawValue: pref) {
            return service
        }
        if let effective = effectiveFeedService {
            return effective
        }
        return .appleMusic
    }

    var needsPreferredServiceChoice: Bool {
        spotify_connected && apple_music_connected && primary_music_service == nil
    }
}

