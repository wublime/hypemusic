import SwiftUI

private enum FeedActionLayout {
    static let buttonSpacing: CGFloat = 8
}

struct FeedActionBar: View {
    let entry: FriendNowPlaying
    /// Viewer's preferred connected service — controls open button label and destination app.
    var preferredOpenService: AppUser.FeedMusicService?
    /// Inner width after card horizontal padding — keeps the button row within the page.
    var contentWidth: CGFloat
    var isPreviewPlaying: Bool
    var isPreviewLoading: Bool
    var isSavedForLater: Bool
    var isResolvingAlbum: Bool
    let onPreview: () -> Void
    let onOpenInMusic: () -> Void
    let onListenLater: () -> Void
    let onReviewAlbum: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        HStack(spacing: FeedActionLayout.buttonSpacing) {
            ForEach(actionItems) { item in
                FeedActionButton(
                    title: item.title,
                    systemImage: item.systemImage,
                    isActive: item.isActive,
                    isLoading: item.id == "preview" ? isPreviewLoading : item.isLoading,
                    action: item.action
                )
                .frame(maxWidth: .infinity)
            }
        }
        .frame(width: contentWidth)
    }

    private var actionItems: [FeedActionItem] {
        var items: [FeedActionItem] = []

        if FeedMusicLinks.canPreview(entry: entry) {
            items.append(
                FeedActionItem(
                    id: "preview",
                    title: isPreviewPlaying ? "Stop" : "Preview",
                    systemImage: isPreviewPlaying ? "stop.fill" : "play.fill",
                    isActive: isPreviewPlaying,
                    action: onPreview
                )
            )
        }

        if FeedMusicLinks.canOpenInMusicApp(entry: entry, preferredService: preferredOpenService) {
            items.append(
                FeedActionItem(
                    id: "open",
                    title: openLabel,
                    systemImage: "arrow.up.forward.square",
                    isActive: false,
                    action: onOpenInMusic
                )
            )
        }

        items.append(
            FeedActionItem(
                id: "later",
                title: isSavedForLater ? "Saved" : "Listen Later",
                systemImage: isSavedForLater ? "bookmark.fill" : "bookmark",
                isActive: isSavedForLater,
                action: onListenLater
            )
        )

        if FeedAlbumResolver.canReview(entry: entry) {
            items.append(
                FeedActionItem(
                    id: "review",
                    title: "Review",
                    systemImage: "star.fill",
                    isActive: false,
                    isLoading: isResolvingAlbum,
                    action: onReviewAlbum
                )
            )
        }

        return items
    }

    private var openLabel: String {
        FeedMusicLinks.openButtonLabel(preferredService: preferredOpenService)
    }
}

private struct FeedActionItem: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isActive: Bool = false
    var isLoading: Bool = false
    let action: () -> Void
}

private struct FeedActionButton: View {
    let title: String
    let systemImage: String
    var isActive: Bool
    var isLoading: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                if isLoading {
                    ProgressView()
                        .scaleEffect(0.85)
                        .tint(palette.accent)
                        .frame(height: 18)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
            .foregroundColor(isActive ? palette.accent : palette.secondaryText(for: colorScheme))
            .background(palette.card(for: colorScheme).opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isActive ? palette.accent.opacity(0.6) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
}
