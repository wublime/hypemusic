import SwiftUI

struct ReviewPost: Identifiable {
    let id: String
    let reviewKind: ReviewKind
    let albumTitle: String
    let parentAlbumTitle: String?
    let artist: String
    let imageURL: String?
    let body: String
    let score: Double
    let username: String
    var likes: Int
    var comments: Int
    var viewerLiked: Bool

    var isSongReview: Bool { reviewKind == .song }
}

extension ReviewPost {
    init(dto: ReviewDTO) {
        id = String(dto.id)
        reviewKind = dto.resolvedKind
        albumTitle = dto.album_title
        parentAlbumTitle = dto.parent_album_title
        artist = dto.artist_name
        imageURL = dto.image_url
        body = dto.body
        score = dto.score
        if let name = dto.username, !name.isEmpty {
            username = name.hasPrefix("@") ? name : "@\(name)"
        } else {
            username = "@listener"
        }
        likes = dto.like_count
        comments = dto.comment_count
        viewerLiked = dto.viewer_liked
    }
}

struct ReviewCard: View {
    let post: ReviewPost
    var onLikeChanged: ((Bool, Int) -> Void)?
    var onCommentCountChanged: ((Int) -> Void)?

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var showComments = false
    @State private var isTogglingLike = false
    @State private var localLiked: Bool
    @State private var localLikeCount: Int
    @State private var localCommentCount: Int
    @State private var engagementError: String?

    init(
        post: ReviewPost,
        onLikeChanged: ((Bool, Int) -> Void)? = nil,
        onCommentCountChanged: ((Int) -> Void)? = nil
    ) {
        self.post = post
        self.onLikeChanged = onLikeChanged
        self.onCommentCountChanged = onCommentCountChanged
        _localLiked = State(initialValue: post.viewerLiked)
        _localLikeCount = State(initialValue: post.likes)
        _localCommentCount = State(initialValue: post.comments)
    }

    private var isPerfectScore: Bool { post.score >= 10.0 }

    private var inkPrimary: Color {
        isPerfectScore ? Color(hexString: "#1A1408") : palette.primaryText(for: colorScheme)
    }

    private var inkSecondary: Color {
        isPerfectScore ? Color(hexString: "#1A1408").opacity(0.68) : palette.secondaryText(for: colorScheme)
    }

    private var inkMuted: Color {
        isPerfectScore ? Color(hexString: "#1A1408").opacity(0.48) : palette.secondaryText(for: colorScheme)
    }

    private var reviewKindPill: some View {
        Text(post.isSongReview ? "Song" : "Album")
            .font(.system(size: 9, weight: .black))
            .tracking(0.6)
            .foregroundColor(post.isSongReview ? palette.accent : inkMuted)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                (post.isSongReview ? palette.accent : inkMuted).opacity(isPerfectScore ? 0.2 : 0.12)
            )
            .clipShape(Capsule())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isPerfectScore {
                perfectTenLabel
            }

            HStack(alignment: .top, spacing: 12) {
                coverThumb
                VStack(alignment: .leading, spacing: 4) {
                    reviewKindPill
                    Text(post.albumTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(inkPrimary)
                        .lineLimit(2)
                    Text("by \(post.artist)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(inkSecondary)
                        .lineLimit(1)
                    if post.isSongReview,
                       let album = post.parentAlbumTitle,
                       !album.isEmpty {
                        Text("from \(album)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(inkMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                ScoreBadge(score: post.score, style: isPerfectScore ? .onAccentSurface : .standard)
            }

            Text(post.body)
                .font(.system(size: 13))
                .foregroundColor(inkPrimary.opacity(isPerfectScore ? 0.92 : 1))
                .lineLimit(6)

            if let engagementError {
                Text(engagementError)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.red.opacity(0.9))
            }

            HStack(spacing: 10) {
                Avatar(onAccentSurface: isPerfectScore)
                Text(post.username)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(inkSecondary)
                Spacer()
                likeButton
                commentButton
            }
        }
        .padding(16)
        .background { cardBackground }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(
            color: isPerfectScore ? Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12) : .clear,
            radius: isPerfectScore ? 10 : 0,
            y: isPerfectScore ? 4 : 0
        )
        .onChange(of: post.viewerLiked) { _, new in localLiked = new }
        .onChange(of: post.likes) { _, new in localLikeCount = new }
        .onChange(of: post.comments) { _, new in localCommentCount = new }
        .sheet(isPresented: $showComments) {
            ReviewCommentsSheet(review: post) { count in
                localCommentCount = count
                onCommentCountChanged?(count)
            }
            .environmentObject(auth)
        }
    }

    private var likeButton: some View {
        Button {
            Task { await toggleLike() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: localLiked ? "heart.fill" : "heart")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(localLiked ? palette.accent : inkMuted)
                Text("\(localLikeCount)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(inkMuted)
            }
        }
        .buttonStyle(.plain)
        .disabled(isTogglingLike || auth.accessToken == nil)
    }

    private var commentButton: some View {
        Button {
            showComments = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "bubble.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(inkMuted)
                Text("\(localCommentCount)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(inkMuted)
            }
        }
        .buttonStyle(.plain)
        .disabled(auth.accessToken == nil)
    }

    private func toggleLike() async {
        guard let token = auth.accessToken, let reviewId = Int(post.id) else {
            engagementError = "Sign in to like reviews."
            return
        }
        engagementError = nil
        isTogglingLike = true
        defer { isTogglingLike = false }
        do {
            let response = try await API.shared.toggleReviewLike(token: token, reviewId: reviewId)
            localLiked = response.liked
            localLikeCount = response.like_count
            onLikeChanged?(response.liked, response.like_count)
        } catch {
            engagementError = (error as? LocalizedError)?.errorDescription ?? "Could not update like."
        }
    }

    private var perfectTenLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: "crown.fill")
                .font(.system(size: 10, weight: .bold))
            Text("PERFECT 10")
                .font(.system(size: 10, weight: .black))
                .tracking(0.8)
        }
        .foregroundColor(inkPrimary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.12))
        .clipShape(Capsule())
    }

    @ViewBuilder
    private var cardBackground: some View {
        if isPerfectScore {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: perfectGradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.14), lineWidth: 1)
                }
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.card(for: colorScheme))
        }
    }

    private var perfectGradientColors: [Color] {
        let accent = palette.accent
        if colorScheme == .dark {
            return [accent.opacity(0.92), accent.opacity(0.72)]
        }
        return [accent.opacity(0.98), accent.opacity(0.82)]
    }

    @ViewBuilder
    private var coverThumb: some View {
        AsyncImage(url: post.imageURL.flatMap { URL(string: $0) }) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: .fill)
            case .failure, .empty:
                (isPerfectScore ? Color.black.opacity(0.12) : Color.gray.opacity(0.25))
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(inkMuted)
                    )
            @unknown default:
                EmptyView()
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            if isPerfectScore {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.18), lineWidth: 1)
            }
        }
    }
}

struct ScoreBadge: View {
    enum Style {
        case standard
        case onAccentSurface
    }

    let score: Double
    var style: Style = .standard
    @Environment(\.appPalette) private var palette

    var body: some View {
        Text(ReviewScoreFormatting.badge(score))
            .font(.system(size: 13, weight: .black))
            .foregroundColor(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var foreground: Color {
        switch style {
        case .standard: return .black
        case .onAccentSurface: return palette.accent
        }
    }

    private var background: Color {
        switch style {
        case .standard: return palette.accent
        case .onAccentSurface: return Color(hexString: "#1A1408")
        }
    }
}

struct Avatar: View {
    var onAccentSurface: Bool = false

    var body: some View {
        ZStack {
            Circle()
                .fill(onAccentSurface ? Color.black.opacity(0.14) : Color.gray.opacity(0.3))
            Image(systemName: "person.fill")
                .foregroundColor(onAccentSurface ? Color(hexString: "#1A1408").opacity(0.5) : .gray)
                .font(.system(size: 12))
        }
        .frame(width: 24, height: 24)
    }
}

struct ReviewCard_Previews: PreviewProvider {
    static var previews: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(mockReviewPosts) { post in
                    ReviewCard(post: post)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .background(AppPalette(preference: .tapIn).background(for: .dark))
        }
        .background(Color.black)
        .previewDisplayName("ReviewCard - Mock List")
    }
}

let mockReviewPosts: [ReviewPost] = [
    .init(id: "1", reviewKind: .album, albumTitle: "DAMN.", parentAlbumTitle: nil, artist: "Kendrick Lamar", imageURL: nil, body: "Wow. This album hits different every single time. Pure storytelling from start to finish.", score: 9.0, username: "@wubezaa", likes: 12, comments: 30, viewerLiked: false),
    .init(id: "2", reviewKind: .song, albumTitle: "HUMBLE.", parentAlbumTitle: "DAMN.", artist: "Kendrick Lamar", imageURL: nil, body: "The beat switch still gives me chills.", score: 9.5, username: "@ztamri", likes: 27, comments: 19, viewerLiked: true),
    .init(id: "3", reviewKind: .album, albumTitle: "2014 Forest Hills Drive", parentAlbumTitle: nil, artist: "J. Cole", imageURL: nil, body: "I love this one — one of the most authentic rap albums of the decade — no features, no filler.", score: 9.8, username: "@ztamri", likes: 27, comments: 19, viewerLiked: true),
    .init(id: "4", reviewKind: .album, albumTitle: "To Pimp a Butterfly", parentAlbumTitle: nil, artist: "Kendrick Lamar", imageURL: nil, body: "A masterpiece. Jazz, funk, and poetry woven into something that still feels urgent a decade later.", score: 10.0, username: "@vinylmaya", likes: 104, comments: 41, viewerLiked: false),
    .init(id: "5", reviewKind: .album, albumTitle: "Blonde", parentAlbumTitle: nil, artist: "Frank Ocean", imageURL: nil, body: "Sparse and intimate — every listen reveals another layer. The sequencing is unreal.", score: 9.4, username: "@nightdrive", likes: 44, comments: 12, viewerLiked: false),
    .init(id: "6", reviewKind: .album, albumTitle: "IGOR", parentAlbumTitle: nil, artist: "Tyler, The Creator", imageURL: nil, body: "Heartbreak as synth-pop. Weird, gorgeous, and somehow his most accessible record.", score: 8.7, username: "@groovebox", likes: 18, comments: 7, viewerLiked: false)
]
