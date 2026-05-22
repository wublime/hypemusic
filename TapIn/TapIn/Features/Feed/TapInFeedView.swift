import MusicKit
import SwiftUI

struct TapInFeedView: View {
    @ObservedObject var networkManager: NetworkManager
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var feedLiveArtwork: MusicKit.Artwork?

    private var items: [FriendNowPlaying] { networkManager.friendFeed }

    private var activeFeedService: AppUser.FeedMusicService? {
        auth.currentUser?.effectiveFeedService
    }

    /// Re-run feed-local artwork refresh when auth or preferred music service changes.
    private var feedArtworkTaskKey: String {
        let token = auth.accessToken ?? ""
        let service = auth.currentUser?.primary_music_service ?? ""
        let apple = auth.currentUser?.apple_music_connected == true ? "1" : "0"
        return "\(token)|\(service)|\(apple)"
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if items.isEmpty {
                    emptyState(width: geo.size.width, height: geo.size.height)
                } else {
                    verticalReelScroll(geo: geo)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("TAP IN")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.5)
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                    if let service = activeFeedService {
                        HStack(spacing: 8) {
                            Text(yourFeedStatusText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(palette.secondaryText(for: colorScheme).opacity(0.85))
                            MusicServiceBadge(service: service, compact: true)
                        }
                    } else if auth.currentUser != nil {
                        Text(feedStatusSubtitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(palette.secondaryText(for: colorScheme).opacity(0.85))
                    } else {
                        Text("Sign in to go live")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(palette.secondaryText(for: colorScheme).opacity(0.85))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: feedArtworkTaskKey) {
            refreshFeedLiveArtwork()
            await pollFeedLiveArtworkWhileVisible()
            feedLiveArtwork = nil
        }
    }

    private var yourFeedStatusText: String {
        if let row = items.first(where: { $0.id == auth.currentUser?.id }),
           let label = row.statusLabel {
            return label
        }
        return "You’re live"
    }

    private var feedStatusSubtitle: String {
        let user = auth.currentUser
        if user?.spotify_connected != true && user?.apple_music_connected != true {
            return "Connect a music service in Profile"
        }
        if user?.needsPreferredServiceChoice == true {
            return "Set preferred service in Profile → Music services"
        }
        return "Friends land here next"
    }

    private func emptyState(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "waveform.path")
                .font(.system(size: 40, weight: .light))
                .foregroundColor(palette.accent.opacity(0.7))
            Text("Sign in and connect Spotify or Apple Music\nto see your live playback.")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(width: width, height: height)
    }

    private func liveArtwork(for entry: FriendNowPlaying) -> MusicKit.Artwork? {
        guard entry.id == auth.currentUser?.id else { return nil }
        return feedLiveArtwork
    }

    private func musicService(for entry: FriendNowPlaying) -> AppUser.FeedMusicService? {
        guard entry.id == auth.currentUser?.id else { return nil }
        return activeFeedService
    }

    private func refreshFeedLiveArtwork() {
        guard auth.currentUser?.effectiveFeedService == .appleMusic,
              let item = SystemMusicPlayer.shared.queue.currentEntry?.item,
              case .song(let song) = item else {
            feedLiveArtwork = nil
            return
        }
        feedLiveArtwork = song.artwork
    }

    private func pollFeedLiveArtworkWhileVisible() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            refreshFeedLiveArtwork()
        }
    }

    @ViewBuilder
    private func verticalReelScroll(geo: GeometryProxy) -> some View {
        let pageHeight = geo.size.height
        let pageWidth = geo.size.width

        if #available(iOS 17.0, *) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(items) { entry in
                        FriendNowPlayingCard(
                            entry: entry,
                            liveArtwork: liveArtwork(for: entry),
                            musicService: musicService(for: entry)
                        ) {
                            Task {
                                await networkManager.toggleFireReaction(
                                    forFriendId: entry.id,
                                    accessToken: auth.accessToken
                                )
                            }
                        }
                        .padding(.horizontal, 20)
                        .frame(width: pageWidth, height: pageHeight)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(items) { entry in
                        FriendNowPlayingCard(
                            entry: entry,
                            liveArtwork: liveArtwork(for: entry),
                            musicService: musicService(for: entry)
                        ) {
                            Task {
                                await networkManager.toggleFireReaction(
                                    forFriendId: entry.id,
                                    accessToken: auth.accessToken
                                )
                            }
                        }
                        .padding(.horizontal, 20)
                        .frame(width: pageWidth)
                        .frame(minHeight: pageHeight)
                    }
                }
            }
        }
    }
}

#Preview {
    ZStack {
        AppPalette(preference: .tapIn).background(for: .dark).ignoresSafeArea()
        TapInFeedView(networkManager: NetworkManager())
            .environmentObject(AuthManager())
    }
}
