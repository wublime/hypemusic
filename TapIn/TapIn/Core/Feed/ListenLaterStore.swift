internal import Combine
import Foundation

/// Locally saved tracks from the Tap In feed (per device).
@MainActor
final class ListenLaterStore: ObservableObject {
    static let shared = ListenLaterStore()

    @Published private(set) var items: [ListenLaterItem] = []

    private let storageKey = "tapin.listenLater"

    private init() {
        load()
    }

    func contains(entry: FriendNowPlaying) -> Bool {
        items.contains { $0.matches(entry: entry) }
    }

    @discardableResult
    func toggle(entry: FriendNowPlaying) -> Bool {
        if let idx = items.firstIndex(where: { $0.matches(entry: entry) }) {
            items.remove(at: idx)
            persist()
            return false
        }
        let item = ListenLaterItem(entry: entry)
        items.insert(item, at: 0)
        if items.count > 100 {
            items = Array(items.prefix(100))
        }
        persist()
        return true
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        if let decoded = try? JSONDecoder().decode([ListenLaterItem].self, from: data) {
            items = decoded
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

struct ListenLaterItem: Codable, Identifiable, Equatable {
    let id: String
    let songTitle: String
    let artistName: String
    let artworkURL: String
    let musicSource: String?
    let sourceTrackID: String?
    let spotifyAlbumId: String?
    let albumTitle: String?
    let savedAt: Date

    init(entry: FriendNowPlaying) {
        id = entry.listenLaterKey
        songTitle = entry.songTitle
        artistName = entry.artistName
        artworkURL = entry.artworkURL
        musicSource = entry.musicSource?.rawValue
        sourceTrackID = entry.sourceTrackID
        spotifyAlbumId = entry.spotifyAlbumId
        albumTitle = entry.albumTitle
        savedAt = Date()
    }

    func matches(entry: FriendNowPlaying) -> Bool {
        id == entry.listenLaterKey
    }
}

extension FriendNowPlaying {
    var listenLaterKey: String {
        if let tid = sourceTrackID, !tid.isEmpty {
            return "\(musicSource?.rawValue ?? "unknown")|\(tid)"
        }
        return "\(musicSource?.rawValue ?? "unknown")|\(songTitle)|\(artistName)"
    }
}
