import SwiftUI

/// Profile stats summary and the signed-in user's review history.
struct MyStatsSheet: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var reviews: [ReviewPost] = []
    @State private var friendsCount = 0
    @State private var isLoading = true
    @State private var loadError: String?

    private var reviewCount: Int { reviews.count }
    private var averageScore: Double? {
        guard !reviews.isEmpty else { return nil }
        let total = reviews.reduce(0.0) { $0 + $1.score }
        return total / Double(reviews.count)
    }
    private var perfectTenCount: Int {
        reviews.filter { $0.score >= 10.0 }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statsGrid

                    VStack(alignment: .leading, spacing: 12) {
                        Text("YOUR REVIEWS")
                            .font(.system(size: 11, weight: .black))
                            .tracking(1.5)
                            .foregroundColor(palette.secondaryText(for: colorScheme))

                        if isLoading && reviews.isEmpty {
                            ProgressView()
                                .tint(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                        } else if let loadError, reviews.isEmpty {
                            Text(loadError)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.red)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else if reviews.isEmpty {
                            Text("You haven't posted a review yet. Search an album from the tab bar to rate one.")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(palette.secondaryText(for: colorScheme))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(reviews) { post in
                                ReviewCard(
                                    post: post,
                                    onLikeChanged: { liked, count in
                                        updateReview(id: post.id) { review in
                                            var updated = review
                                            updated.viewerLiked = liked
                                            updated.likes = count
                                            return updated
                                        }
                                    },
                                    onCommentCountChanged: { count in
                                        updateReview(id: post.id) { review in
                                            var updated = review
                                            updated.comments = count
                                            return updated
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(palette.background(for: colorScheme))
            .navigationTitle("Your stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private var statsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
            ],
            spacing: 10
        ) {
            statCard(
                title: "Reviews",
                value: "\(reviewCount)",
                systemImage: "text.quote"
            )
            statCard(
                title: "Avg score",
                value: averageScore.map { ReviewScoreFormatting.display($0) } ?? "—",
                systemImage: "star.fill"
            )
            statCard(
                title: "Perfect 10s",
                value: "\(perfectTenCount)",
                systemImage: "crown.fill"
            )
            statCard(
                title: "Friends",
                value: "\(friendsCount)",
                systemImage: "person.2.fill"
            )
        }
    }

    private func statCard(title: String, value: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.accent)
            Text(value)
                .font(.system(size: 22, weight: .black))
                .foregroundColor(palette.primaryText(for: colorScheme))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondaryText(for: colorScheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(palette.card(for: colorScheme))
        .cornerRadius(12)
    }

    private func updateReview(id: String, transform: (ReviewPost) -> ReviewPost) {
        guard let idx = reviews.firstIndex(where: { $0.id == id }) else { return }
        reviews[idx] = transform(reviews[idx])
    }

    private func load() async {
        guard let token = auth.accessToken else {
            loadError = "Sign in to view your stats."
            isLoading = false
            return
        }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            async let reviewsTask = API.shared.fetchMyReviews(token: token)
            async let friendsTask = API.shared.fetchFriends(token: token)
            let (dtos, friends) = try await (reviewsTask, friendsTask)
            reviews = dtos.map { ReviewPost(dto: $0) }
            friendsCount = friends.count
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? "Could not load stats."
        }
    }
}

#Preview {
    MyStatsSheet()
        .environmentObject(AuthManager())
        .environment(\.appPalette, AppPalette(preference: .tapIn))
}
