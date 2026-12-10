import SwiftUI

struct HomeView: View {
    @ObservedObject var networkManager: NetworkManager
    @Binding var discoveryFriendsMode: Int
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var showRequestDropSheet = false
    @State private var pinReviewsHeader = false
    /// `popular` or `following` — persisted so the carousel mode sticks.
    @AppStorage("droppingSoonScope") private var droppingSoonScope = "popular"

    private var accent: Color { palette.accent }

    private var displayedReviews: [ReviewPost] {
        discoveryFriendsMode == 0 ? networkManager.discoveryReviews : networkManager.friendsReviews
    }

    private var isLoadingDisplayedReviews: Bool {
        discoveryFriendsMode == 0
            ? networkManager.isLoadingDiscoveryReviews
            : networkManager.isLoadingFriendsReviews
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                droppingThisWeekSection

                reviewsPinnedHeader
                    .opacity(pinReviewsHeader ? 0 : 1)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: ReviewsHeaderMinYKey.self,
                                value: proxy.frame(in: .named("homeScroll")).minY
                            )
                        }
                    }

                reviewsSection
            }
            .coordinateSpace(name: "homeScroll")
        }
        .overlay(alignment: .top) {
            if pinReviewsHeader {
                reviewsPinnedHeader
                    .transition(.opacity)
            }
        }
        .onPreferenceChange(ReviewsHeaderMinYKey.self) { minY in
            let shouldPin = minY < 0
            if shouldPin != pinReviewsHeader {
                pinReviewsHeader = shouldPin
            }
        }
        .animation(.easeInOut(duration: 0.15), value: pinReviewsHeader)
        .refreshable {
            async let releases: Void = networkManager.fetchReleases(
                accessToken: auth.accessToken,
                scope: droppingSoonScope
            )
            async let reviews: Void = networkManager.fetchAllReviewFeeds(
                accessToken: auth.accessToken
            )
            _ = await (releases, reviews)
        }
        .task(id: "\(auth.accessToken ?? "")|\(droppingSoonScope)") {
            await networkManager.fetchReleases(
                accessToken: auth.accessToken,
                scope: droppingSoonScope
            )
            if networkManager.discoveryReviews.isEmpty && networkManager.friendsReviews.isEmpty {
                await networkManager.fetchAllReviewFeeds(accessToken: auth.accessToken)
            }
        }
        .onAppear {
            Task {
                await networkManager.fetchReleases(
                    accessToken: auth.accessToken,
                    scope: droppingSoonScope
                )
            }
        }
        .onChange(of: droppingSoonScope) { _, scope in
            Task {
                await networkManager.fetchReleases(
                    accessToken: auth.accessToken,
                    scope: scope
                )
            }
        }
        .onChange(of: discoveryFriendsMode) { _, mode in
            guard mode == 1,
                  networkManager.friendsReviews.isEmpty,
                  !networkManager.isLoadingFriendsReviews,
                  let token = auth.accessToken else { return }
            Task { await networkManager.fetchFriendsReviews(accessToken: token) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showRequestDropSheet) {
            RequestDropSheet()
                .environmentObject(auth)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var droppingThisWeekSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("DROPPING SOON")
                    .font(.system(size: 11, weight: .black))
                    .tracking(1.5)
                    .foregroundColor(palette.secondaryText(for: colorScheme))

                Spacer(minLength: 8)

                Button {
                    showRequestDropSheet = true
                } label: {
                    Text("Request a drop")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.3)
                        .foregroundColor(accent)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Suggest an upcoming album for the feed")
            }
            .padding(.horizontal, 16)

            DroppingSoonModeToggle(mode: $droppingSoonScope)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    if networkManager.isLoadingReleases && networkManager.releases.isEmpty {
                        ProgressView()
                            .tint(palette.accent)
                            .frame(width: 150, height: 200)
                    } else if networkManager.releases.isEmpty {
                        Text(droppingSoonEmptyCopy)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(palette.secondaryText(for: colorScheme))
                            .frame(width: 240, height: 200, alignment: .leading)
                    } else {
                        ForEach(networkManager.releases) { release in
                            ReleaseCard(
                                title: release.title,
                                artist: release.artist,
                                hypeCount: release.hype_count,
                                artworkURL: release.artwork_url,
                                releaseDateYYYYMMDD: release.release_date,
                                catalogLinks: release.catalogLinks,
                                preferredService: auth.currentUser?.preferredMusicService
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(height: 210)
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var droppingSoonEmptyCopy: String {
        if droppingSoonScope == "following" {
            return "Follow artists to see their upcoming drops here."
        }
        return "No upcoming drops right now. Pull to refresh."
    }

    private var reviewsPinnedHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RECENT REVIEWS")
                .font(.system(size: 11, weight: .black))
                .tracking(1.5)
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .padding(.horizontal, 16)

            DiscoveryFriendsToggle(discoveryFriendsMode: $discoveryFriendsMode)
                .padding(.horizontal, 16)
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            VStack(spacing: 0) {
                palette.background(for: colorScheme)
                Rectangle()
                    .fill(palette.listDivider(for: colorScheme))
                    .frame(height: 0.5)
            }
        }
    }

    private var reviewsSection: some View {
        LazyVStack(spacing: 8) {
            if isLoadingDisplayedReviews && displayedReviews.isEmpty {
                ProgressView()
                    .tint(palette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else if displayedReviews.isEmpty {
                Text(emptyReviewsMessage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                ForEach(displayedReviews) { post in
                    ReviewCard(
                        post: post,
                        onLikeChanged: { liked, count in
                            networkManager.applyReviewLike(
                                reviewId: post.id,
                                liked: liked,
                                likeCount: count
                            )
                        },
                        onCommentCountChanged: { count in
                            networkManager.applyReviewCommentCount(
                                reviewId: post.id,
                                commentCount: count
                            )
                        },
                        onReviewPosted: {
                            Task {
                                await networkManager.fetchAllReviewFeeds(
                                    accessToken: auth.accessToken
                                )
                            }
                        }
                    )
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 32)
    }

    private var emptyReviewsMessage: String {
        if discoveryFriendsMode == 1 {
            return "No reviews from friends yet. Add friends and encourage them to rate an album."
        }
        return "No reviews yet — search an album and be the first."
    }
}

private struct ReviewsHeaderMinYKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = min(value, nextValue())
    }
}
