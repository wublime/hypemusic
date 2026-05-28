import SwiftUI
internal import Combine

@MainActor
final class ArtistDetailViewModel: ObservableObject {
    @Published private(set) var detail: ArtistDetail?
    @Published private(set) var isLoading = true
    @Published private(set) var loadError: String?
    @Published var isFollowing = false
    @Published var isFavorite = false
    @Published private(set) var preferenceError: String?

    func load(spotifyId: String, token: String?) async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let loaded = try await API.shared.fetchArtistDetail(spotifyId: spotifyId, token: token)
            detail = loaded
            isFollowing = loaded.is_following
            isFavorite = loaded.is_favorite
        } catch {
            if Task.isCancelled { return }
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func toggleFollow(
        artist: Artist,
        token: String?,
        currentlyFollowing: Bool
    ) async -> Bool {
        guard let token, !token.isEmpty else {
            preferenceError = "Sign in to follow artists."
            return false
        }
        let previous = isFollowing
        isFollowing = !currentlyFollowing
        preferenceError = nil
        do {
            if currentlyFollowing {
                try await API.shared.unfollowArtist(spotifyId: artist.spotify_id, token: token)
            } else {
                try await API.shared.followArtist(
                    spotifyId: artist.spotify_id,
                    token: token,
                    name: artist.name,
                    imageUrl: artist.image_url
                )
            }
            return true
        } catch {
            isFollowing = previous
            preferenceError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func toggleFavorite(
        artist: Artist,
        token: String?,
        currentlyFavorite: Bool
    ) async -> Bool {
        guard let token, !token.isEmpty else {
            preferenceError = "Sign in to save favorite artists."
            return false
        }
        let previous = isFavorite
        isFavorite = !currentlyFavorite
        preferenceError = nil
        do {
            if currentlyFavorite {
                try await API.shared.unfavoriteArtist(spotifyId: artist.spotify_id, token: token)
            } else {
                try await API.shared.favoriteArtist(
                    spotifyId: artist.spotify_id,
                    token: token,
                    name: artist.name,
                    imageUrl: artist.image_url
                )
            }
            return true
        } catch {
            isFavorite = previous
            preferenceError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }
}

/// Artist profile between search and album detail — distinct circular hero and genre-led layout.
struct ArtistDetailSheet: View {
    let artist: Artist
    var onReviewPosted: (() -> Void)?

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @StateObject private var viewModel = ArtistDetailViewModel()
    @State private var selectedAlbum: Album?
    @State private var isWorkingFollow = false
    @State private var isWorkingFavorite = false

    private var accent: Color { palette.accent }

    private var displayArtist: Artist {
        guard let detail = viewModel.detail else { return artist }
        return Artist(
            name: detail.name,
            spotify_id: detail.spotify_id,
            image_url: detail.image_url ?? artist.image_url,
            genres: detail.genres,
            follower_count: detail.follower_count ?? artist.follower_count
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                palette.background(for: colorScheme).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        heroSection
                        actionButtons
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                        if let preferenceError = viewModel.preferenceError {
                            Text(preferenceError)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.red)
                                .padding(.horizontal, 20)
                                .padding(.top, 8)
                        }
                        albumsSection
                            .padding(.horizontal, 20)
                            .padding(.top, 28)
                            .padding(.bottom, 32)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }
            }
            .sheet(item: $selectedAlbum) { album in
                AlbumDetailSheet(album: album, onReviewPosted: onReviewPosted)
                    .environmentObject(auth)
            }
            .task(id: artist.spotify_id) {
                await viewModel.load(
                    spotifyId: artist.spotify_id,
                    token: auth.accessToken
                )
            }
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                ZStack {
                    accent.opacity(0.22)
                        .blur(radius: 48)
                        .offset(x: geo.size.width * 0.35, y: -20)
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    accent.opacity(0.35),
                                    palette.background(for: colorScheme).opacity(0.1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: geo.size.width * 0.55, height: geo.size.height)
                        .rotationEffect(.degrees(-12))
                        .offset(x: geo.size.width * 0.42)
                }
            }
            .frame(height: 320)

            VStack(alignment: .leading, spacing: 16) {
                portrait
                    .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    Text(displayArtist.name)
                        .font(.system(size: 30, weight: .black))
                        .foregroundColor(palette.primaryText(for: colorScheme))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if let followers = displayArtist.formattedFollowers {
                        Text(followers.uppercased())
                            .font(.system(size: 11, weight: .bold))
                            .tracking(1.1)
                            .foregroundColor(palette.secondaryText(for: colorScheme))
                    }
                }
                .padding(.horizontal, 20)

                if !displayArtist.genres.isEmpty {
                    genreChips
                        .padding(.horizontal, 20)
                }
            }
            .padding(.top, 24)
        }
        .frame(minHeight: 320)
    }

    private var portrait: some View {
        ZStack {
            Circle()
                .fill(accent.opacity(0.25))
                .frame(width: 220, height: 220)
                .blur(radius: 24)

            AsyncImage(url: displayArtist.image_url.flatMap { URL(string: $0) }) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .failure:
                    Circle()
                        .fill(Color.gray.opacity(0.3))
                        .overlay(
                            Image(systemName: "person.fill")
                                .font(.system(size: 48))
                                .foregroundColor(.gray)
                        )
                case .empty:
                    Circle()
                        .fill(Color.gray.opacity(0.15))
                        .overlay(ProgressView().tint(accent))
                @unknown default:
                    EmptyView()
                }
            }
            .frame(width: 200, height: 200)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(accent.opacity(0.6), lineWidth: 2)
            )
            .shadow(color: accent.opacity(0.35), radius: 20, y: 8)
        }
    }

    private var genreChips: some View {
        FlowLayout(spacing: 8) {
            ForEach(displayArtist.genres.prefix(5), id: \.self) { genre in
                Text(genre.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .italic()
                    .tracking(0.6)
                    .foregroundColor(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.12))
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - Actions

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                guard !isWorkingFollow else { return }
                isWorkingFollow = true
                Task {
                    _ = await viewModel.toggleFollow(
                        artist: displayArtist,
                        token: auth.accessToken,
                        currentlyFollowing: viewModel.isFollowing
                    )
                    isWorkingFollow = false
                }
            } label: {
                HStack(spacing: 8) {
                    if isWorkingFollow {
                        ProgressView().tint(viewModel.isFollowing ? .black : accent)
                    }
                    Text(viewModel.isFollowing ? "Following" : "Follow")
                        .font(.system(size: 15, weight: .black))
                }
                .foregroundColor(viewModel.isFollowing ? .black : accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(viewModel.isFollowing ? accent : accent.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading)

            Button {
                guard !isWorkingFavorite else { return }
                isWorkingFavorite = true
                Task {
                    _ = await viewModel.toggleFavorite(
                        artist: displayArtist,
                        token: auth.accessToken,
                        currentlyFavorite: viewModel.isFavorite
                    )
                    isWorkingFavorite = false
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.isFavorite ? "heart.fill" : "heart")
                    Text(viewModel.isFavorite ? "In my favorite artists" : "Add to my favorite artists")
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundColor(viewModel.isFavorite ? accent : palette.primaryText(for: colorScheme))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(
                            viewModel.isFavorite ? accent : palette.secondaryText(for: colorScheme).opacity(0.4),
                            lineWidth: 1.5
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading)
        }
    }

    // MARK: - Albums

    private var albumsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("POPULAR ON TAPIN")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            albumsContent
        }
    }

    @ViewBuilder
    private var albumsContent: some View {
        if viewModel.isLoading {
            HStack(spacing: 10) {
                ProgressView().tint(accent)
                Text("Loading albums…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
        } else if let error = viewModel.loadError {
            Text(error)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.red)
        } else if let albums = viewModel.detail?.popular_albums, !albums.isEmpty {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                ],
                spacing: 18
            ) {
                ForEach(albums) { album in
                    ArtistAlbumCard(album: album) {
                        selectedAlbum = album.asAlbum
                    }
                }
            }
        } else {
            Text("No albums found for this artist.")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(palette.secondaryText(for: colorScheme))
        }
    }
}

// MARK: - Album card

private struct ArtistAlbumCard: View {
    let album: ArtistAlbum
    var onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    AsyncImage(url: album.image_url.flatMap { URL(string: $0) }) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                        case .failure:
                            Color.gray.opacity(0.3)
                                .overlay(Image(systemName: "music.note").foregroundColor(.gray))
                        case .empty:
                            Color.gray.opacity(0.15)
                        @unknown default:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    if album.stats.review_count > 0, let avg = album.stats.average_score {
                        ScoreBadge(score: avg)
                            .padding(6)
                    }
                }

                Text(album.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !album.releaseYear.isEmpty {
                    Text(album.releaseYear)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Simple wrapping layout for genre chips.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var frames: [CGRect] = []

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: y + rowHeight), frames)
    }
}

#if DEBUG
#Preview {
    ArtistDetailSheet(
        artist: Artist(
            name: "Kendrick Lamar",
            spotify_id: "preview",
            image_url: nil,
            genres: ["hip hop", "west coast hip hop"],
            follower_count: 25_000_000
        )
    )
    .environmentObject(AuthManager())
}
#endif
