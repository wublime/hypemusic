import SwiftUI

struct HomeView: View {
    @ObservedObject var networkManager: NetworkManager
    @Binding var discoveryFriendsMode: Int
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var showRequestDropSheet = false

    private var accent: Color { palette.accent }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    droppingThisWeekSection
                }

                Section {
                    reviewsSection
                } header: {
                    reviewsPinnedHeader
                }
            }
        }
        .refreshable {
            await networkManager.fetchReleases()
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
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("DROPPING THIS WEEK")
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

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    if networkManager.releases.isEmpty {
                        ProgressView()
                            .tint(palette.accent)
                            .frame(width: 150, height: 200)
                    } else {
                        ForEach(networkManager.releases) { release in
                            ReleaseCard(
                                title: release.title,
                                artist: release.artist,
                                hypeCount: release.hype_count,
                                artworkURL: release.artwork_url,
                                releaseDateYYYYMMDD: release.release_date
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(height: 210)
        }
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    private var reviewsPinnedHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RECENT REVIEWS")
                .font(.system(size: 11, weight: .black))
                .tracking(1.5)
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .padding(.horizontal, 16)

            HypeToggle(discoveryFriendsMode: $discoveryFriendsMode)
                .padding(.horizontal, 16)
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.background(for: colorScheme))
    }

    private var reviewsSection: some View {
        LazyVStack(spacing: 8) {
            ForEach(mockReviewPosts) { post in
                ReviewCard(post: post)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }
}
