import MusicKit
import SwiftUI

struct HypeFeedView: View {
    @ObservedObject var networkManager: NetworkManager
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var feedLiveArtwork: MusicKit.Artwork?

    private var items: [FriendNowPlaying] { networkManager.friendFeed }

    private var activeFeedService: AppUser.FeedMusicService? {
        auth.currentUser?.effectiveFeedService
    }

    /// Re-run feed polling when auth or preferred music service changes.
    private var feedTaskKey: String {
        let token = auth.accessToken ?? ""
        let service = auth.currentUser?.primary_music_service ?? ""
        return "\(token)|\(service)"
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
                    Text("HYPE FEED")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.5)
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                    if let service = activeFeedService {
                        HStack(spacing: 8) {
                            Text("You’re live")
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
        .task(id: feedTaskKey) {
            refreshFeedLiveArtwork()
            await networkManager.fetchFriendFeed(accessToken: auth.accessToken)
            AppleMusicPlaybackPublisher.shared.startIfNeeded(auth: auth)
            await pollFeedWhileVisible()
            AppleMusicPlaybackPublisher.shared.stop()
            feedLiveArtwork = nil
        }
        .onChange(of: auth.currentUser?.primary_music_service) { _, _ in
            AppleMusicPlaybackPublisher.shared.startIfNeeded(auth: auth)
            refreshFeedLiveArtwork()
            Task {
                await networkManager.fetchFriendFeed(accessToken: auth.accessToken)
            }
        }
        .onChange(of: auth.currentUser?.apple_music_connected) { _, _ in
            AppleMusicPlaybackPublisher.shared.startIfNeeded(auth: auth)
        }
    }

    private var feedStatusSubtitle: String {
        let user = auth.currentUser
        if user?.spotify_connected != true && user?.apple_music_connected != true {
            return "Connect a music service in Profile"
        }
        if user?.needsPreferredServiceChoice == true {
            return "Choose Hype Feed preference in Profile"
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

    private func pollFeedWhileVisible() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            refreshFeedLiveArtwork()
            await networkManager.fetchFriendFeed(accessToken: auth.accessToken)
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
        AppPalette(preference: .hype).background(for: .dark).ignoresSafeArea()
        HypeFeedView(networkManager: NetworkManager())
            .environmentObject(AuthManager())
    }
}
