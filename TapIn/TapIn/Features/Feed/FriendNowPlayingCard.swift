import MusicKit
import SwiftUI

// MARK: - Full-screen reel card (used by TapInFeedView)

struct FriendNowPlayingCard: View {
    let entry: FriendNowPlaying
    /// Width of the reel page from `TapInFeedView` — required so paging scroll does not lay out unbounded width.
    var contentWidth: CGFloat
    var contentHeight: CGFloat
    var liveArtwork: MusicKit.Artwork? = nil
    var musicService: AppUser.FeedMusicService? = nil
    /// Viewer's preferred service for the "Open" action (Apple Music / Spotify).
    var preferredOpenService: AppUser.FeedMusicService? = nil
    var isPreviewPlaying: Bool = false
    var isPreviewLoading: Bool = false
    var isSavedForLater: Bool = false
    var isResolvingAlbum: Bool = false
    let onPreview: () -> Void
    let onOpenInMusic: () -> Void
    let onListenLater: () -> Void
    let onReviewAlbum: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    /// Feed chrome sits on a dark blurred backdrop — always use light-on-dark text.
    private var feedTextScheme: ColorScheme { .dark }

    private var vinylStyle: FeedVinylStyle {
        switch entry.playbackState {
        case .live: return .live
        case .history: return .history
        case .idle: return .idle
        }
    }

    private var progressTimelineInterval: Double {
        entry.showsProgressRing ? 1.0 / 30.0 : 1.0
    }

    var body: some View {
        ZStack(alignment: .top) {
            FeedBlurredBackground(artworkURL: entry.artworkURL, fallbackArtwork: liveArtwork)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                    .padding(.top, 52)

                Spacer(minLength: 8)

                TimelineView(.animation(minimumInterval: progressTimelineInterval, paused: false)) { context in
                    SpinningRecordView(
                        style: vinylStyle,
                        isPlaying: entry.isPlaying,
                        artworkURL: entry.artworkURL,
                        fallbackArtwork: liveArtwork,
                        progressFraction: entry.progressFraction(at: context.date)
                    )
                }

                Spacer(minLength: 16)

                trackInfo
                    .padding(.horizontal, 24)

                if entry.playbackState == .live, !entry.isPlaying, entry.durationMs != nil {
                    Text("Paused")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.2)
                        .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.9))
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                }

                FeedActionBar(
                    entry: entry,
                    preferredOpenService: preferredOpenService,
                    contentWidth: actionBarWidth,
                    isPreviewPlaying: isPreviewPlaying,
                    isPreviewLoading: isPreviewLoading,
                    isSavedForLater: isSavedForLater,
                    isResolvingAlbum: isResolvingAlbum,
                    onPreview: onPreview,
                    onOpenInMusic: onOpenInMusic,
                    onListenLater: onListenLater,
                    onReviewAlbum: onReviewAlbum
                )
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, FeedLayout.actionBarChromePadding)
            }
            .frame(width: contentWidth, height: contentHeight, alignment: .top)
        }
        .frame(width: contentWidth, height: contentHeight, alignment: .top)
    }

    private var actionBarWidth: CGFloat {
        max(0, contentWidth - 32)
    }

    /// Own-card preferred service from the feed, otherwise the row's `musicSource`.
    private var displayMusicService: AppUser.FeedMusicService? {
        musicService ?? entry.musicSource
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            FeedFriendAvatar(
                avatarURL: entry.avatarURL,
                username: entry.username,
                isLive: entry.statusShowsLiveDot
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.username)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(palette.primaryText(for: feedTextScheme))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let displayMusicService {
                        MusicServiceBadge(service: displayMusicService, compact: true)
                            .layoutPriority(1)
                    }
                    if let status = entry.statusLabel {
                        statusPill(status)
                            .layoutPriority(0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
    }

    private func statusPill(_ text: String) -> some View {
        HStack(spacing: 5) {
            if entry.statusShowsLiveDot {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.95))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.12))
        .clipShape(Capsule())
    }

    private var trackInfo: some View {
        VStack(spacing: 6) {
            Text(entry.songTitle)
                .font(.system(size: 26, weight: .black))
                .foregroundColor(palette.primaryText(for: feedTextScheme))
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Text(entry.artistName)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(palette.secondaryText(for: feedTextScheme))
                .multilineTextAlignment(.center)
                .lineLimit(1)

            if let album = entry.albumTitle, !album.isEmpty {
                Text(album)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: feedTextScheme).opacity(0.75))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Compact card (optional layouts)

struct FriendNowPlayingCompact: View {
    let entry: FriendNowPlaying

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            FeedFriendAvatar(
                avatarURL: entry.avatarURL,
                username: entry.username,
                isLive: entry.statusShowsLiveDot,
                size: 44
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.songTitle)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                    .lineLimit(1)
                Text(entry.artistName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .lineLimit(1)
                if let status = entry.statusLabel {
                    Text(status)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.accent.opacity(0.9))
                }
            }
            Spacer()
        }
        .padding(14)
        .background(palette.card(for: colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

#if DEBUG
#Preview("Reel card") {
    ZStack {
        AppPalette(preference: .tapIn).background(for: .dark).ignoresSafeArea()
        FriendNowPlayingCard(
            entry: .previewPlaying,
            contentWidth: 390,
            contentHeight: 640,
            onPreview: {},
            onOpenInMusic: {},
            onListenLater: {},
            onReviewAlbum: {}
        )
        .padding(.horizontal, 20)
    }
}

#Preview("Compact") {
    ZStack {
        AppPalette(preference: .tapIn).background(for: .dark).ignoresSafeArea()
        FriendNowPlayingCompact(entry: .previewHistory)
            .padding(20)
    }
}
#endif
