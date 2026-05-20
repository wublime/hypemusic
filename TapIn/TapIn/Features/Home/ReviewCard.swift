import SwiftUI

struct ReviewPost: Identifiable {
    let id: String
    let albumTitle: String
    let artist: String
    let imageURL: String?
    let body: String
    let score: Double
    let username: String
    let views: Int
    let likes: Int
    let comments: Int
}

extension ReviewPost {
    init(dto: ReviewDTO) {
        id = String(dto.id)
        albumTitle = dto.album_title
        artist = dto.artist_name
        imageURL = dto.image_url
        body = dto.body
        score = dto.score
        if let name = dto.username, !name.isEmpty {
            username = name.hasPrefix("@") ? name : "@\(name)"
        } else {
            username = "@listener"
        }
        views = 0
        likes = 0
        comments = 0
    }
}

struct ReviewCard: View {
    let post: ReviewPost
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var isPerfectScore: Bool { post.score >= 10.0 }

    /// High-contrast ink on the gold perfect-10 surface.
    private var inkPrimary: Color {
        isPerfectScore ? Color(hexString: "#1A1408") : palette.primaryText(for: colorScheme)
    }

    private var inkSecondary: Color {
        isPerfectScore ? Color(hexString: "#1A1408").opacity(0.68) : palette.secondaryText(for: colorScheme)
    }

    private var inkMuted: Color {
        isPerfectScore ? Color(hexString: "#1A1408").opacity(0.48) : palette.secondaryText(for: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isPerfectScore {
                perfectTenLabel
            }

            HStack(alignment: .top, spacing: 12) {
                coverThumb
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.albumTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(inkPrimary)
                        .lineLimit(2)
                    Text("by \(post.artist)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                ScoreBadge(score: post.score, style: isPerfectScore ? .onAccentSurface : .standard)
            }

            Text(post.body)
                .font(.system(size: 13))
                .foregroundColor(inkPrimary.opacity(isPerfectScore ? 0.92 : 1))
                .lineLimit(6)

            HStack(spacing: 10) {
                Avatar(onAccentSurface: isPerfectScore)
                Text(post.username)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(inkSecondary)
                Spacer()
                ActionStat(system: "eye", value: post.views, tint: inkMuted)
                ActionStat(system: "heart", value: post.likes, tint: inkMuted)
                ActionStat(system: "bubble.right", value: post.comments, tint: inkMuted)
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
            return [
                accent.opacity(0.92),
                accent.opacity(0.72),
            ]
        }
        return [
            accent.opacity(0.98),
            accent.opacity(0.82),
        ]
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

struct ActionStat: View {
    let system: String
    let value: Int
    var tint: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var resolvedTint: Color {
        tint ?? palette.secondaryText(for: colorScheme)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: system)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(resolvedTint)
            Text("\(value)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(resolvedTint)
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
    .init(id: "1", albumTitle: "DAMN.", artist: "Kendrick Lamar", imageURL: nil, body: "Wow. This album hits different every single time. Pure storytelling from start to finish.", score: 9.0, username: "@wubezaa", views: 420, likes: 12, comments: 30),
    .init(id: "2", albumTitle: "2014 Forest Hills Drive", artist: "J. Cole", imageURL: nil, body: "I love this one — one of the most authentic rap albums of the decade — no features, no filler.", score: 9.8, username: "@ztamri", views: 446, likes: 27, comments: 19),
    .init(id: "3", albumTitle: "To Pimp a Butterfly", artist: "Kendrick Lamar", imageURL: nil, body: "A masterpiece. Jazz, funk, and poetry woven into something that still feels urgent a decade later.", score: 10.0, username: "@vinylmaya", views: 892, likes: 104, comments: 41),
    .init(id: "4", albumTitle: "Blonde", artist: "Frank Ocean", imageURL: nil, body: "Sparse and intimate — every listen reveals another layer. The sequencing is unreal.", score: 9.4, username: "@nightdrive", views: 318, likes: 44, comments: 12),
    .init(id: "5", albumTitle: "IGOR", artist: "Tyler, The Creator", imageURL: nil, body: "Heartbreak as synth-pop. Weird, gorgeous, and somehow his most accessible record.", score: 8.7, username: "@groovebox", views: 201, likes: 18, comments: 7)
]
