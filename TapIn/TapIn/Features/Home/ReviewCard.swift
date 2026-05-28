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
    let avatarURL: String?
    let spotifyAlbumId: String
    let spotifyTrackId: String?
    let releaseDate: String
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
        avatarURL = dto.avatar_url
        spotifyAlbumId = dto.spotify_album_id
        spotifyTrackId = dto.spotify_track_id
        releaseDate = dto.release_date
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
    var onReviewPosted: (() -> Void)?

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var showComments = false
    @State private var isTogglingLike = false
    @State private var localLiked: Bool
    @State private var localLikeCount: Int
    @State private var localCommentCount: Int
    @State private var engagementError: String?
    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?
    @State private var selectedSong: Song?

    init(
        post: ReviewPost,
        onLikeChanged: ((Bool, Int) -> Void)? = nil,
        onCommentCountChanged: ((Int) -> Void)? = nil,
        onReviewPosted: (() -> Void)? = nil
    ) {
        self.post = post
        self.onLikeChanged = onLikeChanged
        self.onCommentCountChanged = onCommentCountChanged
        self.onReviewPosted = onReviewPosted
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

    private var subtitleFont: Font { .system(size: 13, weight: .medium) }

    @ViewBuilder
    private var subtitleLine: some View {
        if post.isSongReview,
           let album = post.parentAlbumTitle,
           !album.isEmpty {
            HStack(spacing: 0) {
                Button(action: openArtist) {
                    Text("by \(post.artist)")
                        .font(subtitleFont)
                        .foregroundColor(inkSecondary)
                }
                .buttonStyle(.plain)
                Text(" · from ")
                    .font(subtitleFont)
                    .foregroundColor(inkSecondary)
                Button {
                    selectedAlbum = albumStub(forParent: true)
                } label: {
                    Text(album)
                        .font(subtitleFont)
                        .foregroundColor(inkSecondary)
                        .underline()
                }
                .buttonStyle(.plain)
            }
            .lineLimit(2)
        } else {
            Button(action: openArtist) {
                Text("by \(post.artist)")
                    .font(subtitleFont)
                    .foregroundColor(inkSecondary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
        }
    }

    private var reviewKindPill: some View {
        Text(post.isSongReview ? "Song" : "Album")
            .font(.system(size: 9, weight: .black))
            .tracking(0.6)
            .foregroundColor(reviewKindPillForeground)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(reviewKindPillBackground)
            .clipShape(Capsule())
    }

    private var reviewKindPillForeground: Color {
        if isPerfectScore {
            return Color(hexString: "#1A1408")
        }
        if post.isSongReview {
            return palette.accent
        }
        return inkMuted
    }

    private var reviewKindPillBackground: Color {
        if isPerfectScore {
            return Color.black.opacity(0.12)
        }
        if post.isSongReview {
            return palette.accent.opacity(0.12)
        }
        return inkMuted.opacity(0.12)
    }

    private var scoreColumn: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ScoreBadge(score: post.score, style: isPerfectScore ? .onAccentSurface : .standard)
            reviewKindPill
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isPerfectScore {
                perfectTenLabel
            }

            HStack(alignment: .top, spacing: 12) {
                Button(action: openPrimaryCatalog) {
                    coverThumb
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 4) {
                    Button(action: openPrimaryCatalog) {
                        Text(post.albumTitle)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(inkPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    subtitleLine
                }
                Spacer(minLength: 0)
                scoreColumn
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
                FeedFriendAvatar(
                    avatarURL: post.avatarURL,
                    username: post.username,
                    isLive: false,
                    size: 24
                )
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
        .sheet(item: $selectedAlbum) { album in
            AlbumDetailSheet(album: album, onReviewPosted: onReviewPosted)
                .environmentObject(auth)
        }
        .sheet(item: $selectedArtist) { artist in
            ArtistDetailSheet(artist: artist, onReviewPosted: onReviewPosted)
                .environmentObject(auth)
        }
        .sheet(item: $selectedSong) { song in
            SongReviewSheet(song: song, onSubmitted: onReviewPosted)
                .environmentObject(auth)
        }
    }

    private func albumStub(forParent: Bool = false) -> Album {
        if post.isSongReview && forParent {
            return Album(
                name: post.parentAlbumTitle ?? post.albumTitle,
                artist: post.artist,
                release_date: post.releaseDate,
                spotify_id: post.spotifyAlbumId,
                image_url: post.imageURL
            )
        }
        return Album(
            name: post.albumTitle,
            artist: post.artist,
            release_date: post.releaseDate,
            spotify_id: post.spotifyAlbumId,
            image_url: post.imageURL
        )
    }

    private func songStubFromPost() -> Song {
        Song(
            name: post.albumTitle,
            artist: post.artist,
            album: post.parentAlbumTitle ?? "",
            release_date: post.releaseDate,
            spotify_id: post.spotifyTrackId ?? "",
            spotify_album_id: post.spotifyAlbumId.isEmpty ? nil : post.spotifyAlbumId,
            image_url: post.imageURL,
            preview_url: nil,
            duration_ms: 0
        )
    }

    private func openPrimaryCatalog() {
        if post.isSongReview {
            Task { await presentSongSheet() }
        } else if !post.spotifyAlbumId.isEmpty {
            selectedAlbum = albumStub()
        }
    }

    private func openArtist() {
        Task { await resolveAndPresentArtist() }
    }

    @MainActor
    private func presentSongSheet() async {
        var song = songStubFromPost()
        if let trackId = post.spotifyTrackId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trackId.isEmpty,
           let detail = try? await API.shared.fetchTrackDetail(spotifyId: trackId) {
            song = detail
        }
        selectedSong = song
    }

    @MainActor
    private func resolveAndPresentArtist() async {
        let albumId = post.spotifyAlbumId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !albumId.isEmpty {
            if let detail = try? await API.shared.fetchAlbumDetail(spotifyId: albumId),
               let artistId = detail.artist_spotify_id?.trimmingCharacters(in: .whitespacesAndNewlines),
               !artistId.isEmpty {
                selectedArtist = Artist(
                    name: post.artist,
                    spotify_id: artistId,
                    image_url: nil,
                    genres: [],
                    follower_count: nil
                )
                return
            }
        }
        if let results = try? await API.shared.searchArtists(query: post.artist),
           let first = results.first {
            selectedArtist = first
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
    .init(id: "1", reviewKind: .album, albumTitle: "DAMN.", parentAlbumTitle: nil, artist: "Kendrick Lamar", imageURL: nil, body: "Wow. This album hits different every single time. Pure storytelling from start to finish.", score: 9.0, username: "@wubezaa", avatarURL: nil, spotifyAlbumId: "mock-album-1", spotifyTrackId: nil, releaseDate: "2017-04-14", likes: 12, comments: 30, viewerLiked: false),
    .init(id: "2", reviewKind: .song, albumTitle: "HUMBLE.", parentAlbumTitle: "DAMN.", artist: "Kendrick Lamar", imageURL: nil, body: "The beat switch still gives me chills.", score: 9.5, username: "@ztamri", avatarURL: nil, spotifyAlbumId: "mock-album-1", spotifyTrackId: "mock-track-1", releaseDate: "2017-04-14", likes: 27, comments: 19, viewerLiked: true),
    .init(id: "3", reviewKind: .album, albumTitle: "2014 Forest Hills Drive", parentAlbumTitle: nil, artist: "J. Cole", imageURL: nil, body: "I love this one — one of the most authentic rap albums of the decade — no features, no filler.", score: 9.8, username: "@ztamri", avatarURL: nil, spotifyAlbumId: "mock-album-3", spotifyTrackId: nil, releaseDate: "2014-12-09", likes: 27, comments: 19, viewerLiked: true),
    .init(id: "4", reviewKind: .album, albumTitle: "To Pimp a Butterfly", parentAlbumTitle: nil, artist: "Kendrick Lamar", imageURL: nil, body: "A masterpiece. Jazz, funk, and poetry woven into something that still feels urgent a decade later.", score: 10.0, username: "@vinylmaya", avatarURL: nil, spotifyAlbumId: "mock-album-4", spotifyTrackId: nil, releaseDate: "2015-03-15", likes: 104, comments: 41, viewerLiked: false),
    .init(id: "5", reviewKind: .album, albumTitle: "Blonde", parentAlbumTitle: nil, artist: "Frank Ocean", imageURL: nil, body: "Sparse and intimate — every listen reveals another layer. The sequencing is unreal.", score: 9.4, username: "@nightdrive", avatarURL: nil, spotifyAlbumId: "mock-album-5", spotifyTrackId: nil, releaseDate: "2016-08-20", likes: 44, comments: 12, viewerLiked: false),
    .init(id: "6", reviewKind: .album, albumTitle: "IGOR", parentAlbumTitle: nil, artist: "Tyler, The Creator", imageURL: nil, body: "Heartbreak as synth-pop. Weird, gorgeous, and somehow his most accessible record.", score: 8.7, username: "@groovebox", avatarURL: nil, spotifyAlbumId: "mock-album-6", spotifyTrackId: nil, releaseDate: "2019-05-17", likes: 18, comments: 7, viewerLiked: false)
]
