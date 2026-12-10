import MusicKit
import SwiftUI

struct TapInFeedView: View {
    @ObservedObject var networkManager: NetworkManager
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @ObservedObject private var listenLater = ListenLaterStore.shared
    @ObservedObject private var previewPlayer = FeedPreviewPlayer.shared

    @State private var feedLiveArtwork: MusicKit.Artwork?
    @State private var scrolledEntryId: String?
    @State private var reviewAlbum: Album?
    @State private var reviewSong: SpotifyTrack?
    @State private var reviewChooserEntry: FriendNowPlaying?
    @State private var isResolvingReview = false
    @State private var showSwipeHint = !UserDefaults.standard.bool(forKey: Self.swipeHintDismissedKey)

    private static let swipeHintDismissedKey = "tapin.feed.swipeHintDismissed"

    private var sortedItems: [FriendNowPlaying] {
        let me = auth.currentUser?.id
        let mine = networkManager.friendFeed.filter { $0.id == me }
        let others = networkManager.friendFeed
            .filter { $0.id != me }
            .sorted { $0.feedSortRank < $1.feedSortRank }
        return mine + others
    }

    private var listeningCount: Int {
        networkManager.friendFeed.filter { $0.playbackState == .live && ($0.isPlaying || $0.isAppActive) }.count
    }

    private var activeFeedService: AppUser.FeedMusicService? {
        auth.currentUser?.effectiveFeedService
    }

    private var feedArtworkTaskKey: String {
        let token = auth.accessToken ?? ""
        let service = auth.currentUser?.primary_music_service ?? ""
        let apple = auth.currentUser?.apple_music_connected == true ? "1" : "0"
        return "\(token)|\(service)|\(apple)"
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if sortedItems.isEmpty {
                    emptyState(width: geo.size.width, height: geo.size.height)
                } else {
                    verticalReelScroll(geo: geo)
                    pageIndicator
                }

                if showSwipeHint, sortedItems.count > 1 {
                    swipeHint
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 16)
                }

                feedHeader
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.horizontal, 20)
                    .safeAreaPadding(.top, 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .refreshable {
            await networkManager.fetchFriendFeed(accessToken: auth.accessToken)
        }
        .task(id: feedArtworkTaskKey) {
            refreshFeedLiveArtwork()
            await pollFeedLiveArtworkWhileVisible()
            feedLiveArtwork = nil
        }
        .onDisappear {
            previewPlayer.stop()
        }
        .sheet(item: $reviewAlbum) { album in
            AlbumDetailSheet(album: album, onReviewPosted: {
                Task {
                    await networkManager.fetchAllReviewFeeds(accessToken: auth.accessToken)
                }
            })
            .environmentObject(auth)
        }
        .sheet(item: $reviewSong) { song in
            SongReviewSheet(song: song, onSubmitted: {
                Task {
                    await networkManager.fetchAllReviewFeeds(accessToken: auth.accessToken)
                }
            })
            .environmentObject(auth)
        }
        .confirmationDialog(
            "What do you want to review?",
            isPresented: Binding(
                get: { reviewChooserEntry != nil },
                set: { if !$0 { reviewChooserEntry = nil } }
            ),
            titleVisibility: .visible,
            presenting: reviewChooserEntry
        ) { entry in
            Button("Review song") {
                let target = entry
                reviewChooserEntry = nil
                openSongReview(for: target)
            }
            Button("Review album") {
                let target = entry
                reviewChooserEntry = nil
                openAlbumReview(for: target)
            }
            Button("Cancel", role: .cancel) {
                reviewChooserEntry = nil
            }
        }
    }

    /// Feed overlays sit on dark media — keep text light regardless of app light/dark mode.
    private var feedTextScheme: ColorScheme { .dark }

    private var feedHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("TAP IN")
                    .font(.system(size: 11, weight: .black))
                    .tracking(1.5)
                    .foregroundColor(palette.secondaryText(for: feedTextScheme))
                Spacer()
                if listeningCount > 0 {
                    Text("\(listeningCount) listening")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.accent.opacity(0.9))
                }
            }

            if auth.currentUser == nil {
                Text("Sign in to go live")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.85))
            } else if activeFeedService == nil {
                Text(feedStatusSubtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.85))
            }
        }
    }

    private var pageIndicator: some View {
        HStack {
            Spacer()
            VStack(spacing: 6) {
                ForEach(sortedItems) { entry in
                    Circle()
                        .fill(entry.id == scrolledEntryId ? palette.accent : palette.secondaryText(for: feedTextScheme).opacity(0.35))
                        .frame(width: entry.id == scrolledEntryId ? 7 : 5, height: entry.id == scrolledEntryId ? 7 : 5)
                }
            }
            .padding(.trailing, 10)
            .safeAreaPadding(.top, 52)
        }
    }

    private var swipeHint: some View {
        Button {
            showSwipeHint = false
            UserDefaults.standard.set(true, forKey: Self.swipeHintDismissedKey)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.up")
                Text("Swipe for more")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.8))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.12))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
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
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "waveform.path")
                    .font(.system(size: 40, weight: .light))
                    .foregroundColor(palette.accent.opacity(0.7))
                Text("Connect Spotify or Apple Music\nto show up here.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: feedTextScheme))
                    .multilineTextAlignment(.center)
                Text("Invite friends — when they join, their live and recent listens appear in this feed.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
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

    private func presentReviewChooser(for entry: FriendNowPlaying) {
        guard !isResolvingReview else { return }
        reviewChooserEntry = entry
    }

    private func openAlbumReview(for entry: FriendNowPlaying) {
        guard !isResolvingReview else { return }
        isResolvingReview = true
        Task {
            defer { isResolvingReview = false }
            do {
                if let album = try await FeedAlbumResolver.resolveAlbum(for: entry) {
                    reviewAlbum = album
                }
            } catch {
                print("[TapInFeedView] album resolve failed: \(error)")
            }
        }
    }

    private func openSongReview(for entry: FriendNowPlaying) {
        guard !isResolvingReview else { return }
        isResolvingReview = true
        Task {
            defer { isResolvingReview = false }
            do {
                if let song = try await FeedSongResolver.resolveSong(for: entry) {
                    reviewSong = song
                }
            } catch {
                print("[TapInFeedView] song resolve failed: \(error)")
            }
        }
    }

    @ViewBuilder
    private func verticalReelScroll(geo: GeometryProxy) -> some View {
        let pageHeight = geo.size.height
        let pageWidth = geo.size.width

        if #available(iOS 17.0, *) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sortedItems) { entry in
                        card(for: entry, pageWidth: pageWidth, pageHeight: pageHeight)
                            .frame(width: pageWidth, height: pageHeight, alignment: .topLeading)
                            .id(entry.id)
                    }
                }
                .frame(width: pageWidth)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $scrolledEntryId)
            .clipped()
            .onAppear {
                if scrolledEntryId == nil {
                    scrolledEntryId = sortedItems.first?.id
                }
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(sortedItems.enumerated()), id: \.element.id) { index, entry in
                        card(for: entry, pageWidth: pageWidth, pageHeight: pageHeight)
                            .frame(width: pageWidth, height: pageHeight, alignment: .topLeading)
                            .id(entry.id)
                            .onAppear { scrolledEntryId = entry.id }
                    }
                }
                .frame(width: pageWidth)
            }
            .clipped()
        }
    }

    @ViewBuilder
    private func card(for entry: FriendNowPlaying, pageWidth: CGFloat, pageHeight: CGFloat) -> some View {
        FriendNowPlayingCard(
            entry: entry,
            contentWidth: pageWidth,
            contentHeight: pageHeight,
            liveArtwork: liveArtwork(for: entry),
            musicService: musicService(for: entry),
            preferredOpenService: auth.currentUser?.effectiveFeedService,
            isPreviewPlaying: previewPlayer.playingEntryId == entry.id,
            isPreviewLoading: previewPlayer.loadingEntryId == entry.id,
            isSavedForLater: listenLater.contains(entry: entry),
            isResolvingAlbum: isResolvingReview,
            onPreview: {
                Task {
                    await previewPlayer.togglePreview(for: entry)
                }
            },
            onOpenInMusic: {
                Task {
                    await FeedMusicLinks.openInMusicApp(
                        entry: entry,
                        preferredService: auth.currentUser?.effectiveFeedService
                    )
                }
            },
            onListenLater: { _ = listenLater.toggle(entry: entry) },
            onReviewAlbum: { presentReviewChooser(for: entry) }
        )
    }
}

#Preview {
    ZStack {
        AppPalette(preference: .tapIn).background(for: .dark).ignoresSafeArea()
        TapInFeedView(networkManager: NetworkManager())
            .environmentObject(AuthManager())
    }
}
