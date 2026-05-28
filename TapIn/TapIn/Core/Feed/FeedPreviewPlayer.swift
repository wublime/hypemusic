import AVFoundation
import Foundation
import MusicKit
internal import Combine

/// Plays 30s preview clips from feed rows (`preview_url`), resolving URLs on demand when missing.
@MainActor
final class FeedPreviewPlayer: ObservableObject {
    static let shared = FeedPreviewPlayer()

    @Published private(set) var playingEntryId: String?
    @Published private(set) var loadingEntryId: String?

    private var player: AVPlayer?
    private var resolvedPreviewURLs: [String: String] = [:]

    private init() {}

    func togglePreview(for entry: FriendNowPlaying) async {
        if playingEntryId == entry.id {
            stop()
            return
        }

        loadingEntryId = entry.id
        defer {
            if loadingEntryId == entry.id {
                loadingEntryId = nil
            }
        }

        guard let urlString = await resolvePreviewURL(for: entry),
              let url = URL(string: urlString),
              !urlString.isEmpty else {
            stop()
            return
        }

        resolvedPreviewURLs[entry.id] = urlString
        play(url: url, entryId: entry.id)
    }

    func stop() {
        player?.pause()
        player = nil
        playingEntryId = nil
        loadingEntryId = nil
    }

    var isPlaying: Bool { playingEntryId != nil }

    private func play(url: URL, entryId: String) {
        player?.pause()
        player = nil
        playingEntryId = nil
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            print("[FeedPreviewPlayer] audio session: \(error)")
        }

        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        playingEntryId = entryId
        player?.play()
    }

    private func resolvePreviewURL(for entry: FriendNowPlaying) async -> String? {
        if let cached = resolvedPreviewURLs[entry.id] {
            return cached
        }
        if let existing = entry.previewURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty,
           URL(string: existing) != nil {
            return existing
        }
        guard let trackID = entry.sourceTrackID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trackID.isEmpty,
              let source = entry.musicSource else {
            return await FeedMusicLinks.resolveAppleMusicPreviewURL(for: entry)
        }

        switch source {
        case .spotify:
            do {
                if let url = try await API.shared.fetchTrackPreview(musicSource: source.rawValue, trackId: trackID) {
                    return url
                }
            } catch {
                print("[FeedPreviewPlayer] Spotify preview lookup failed: \(error)")
            }
        case .appleMusic:
            if let url = await Self.appleMusicPreviewURL(catalogID: trackID) {
                return url
            }
        }

        return await FeedMusicLinks.resolveAppleMusicPreviewURL(for: entry)
    }

    private static func appleMusicPreviewURL(catalogID: String) async -> String? {
        let id = MusicItemID(catalogID)
        var request = MusicCatalogResourceRequest<MusicKit.Song>(matching: \.id, equalTo: id)
        request.limit = 1
        do {
            let response = try await request.response()
            return response.items.first?.previewAssets?.first?.url?.absoluteString
        } catch {
            print("[FeedPreviewPlayer] Apple Music preview lookup failed: \(error)")
            return nil
        }
    }
}
