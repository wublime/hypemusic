import SwiftUI
internal import Combine

@MainActor
final class AlbumDetailViewModel: ObservableObject {
    @Published private(set) var detail: AlbumDetail?
    @Published private(set) var isLoading = true
    @Published private(set) var loadError: String?

    func load(spotifyId: String) async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            detail = try await API.shared.fetchAlbumDetail(spotifyId: spotifyId)
        } catch {
            if Task.isCancelled { return }
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// Album page between search and review — hero, stats, tracklist, rate CTA.
struct AlbumDetailSheet: View {
    let album: Album
    var onReviewPosted: (() -> Void)?

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @StateObject private var viewModel = AlbumDetailViewModel()
    @State private var showReviewSheet = false

    private var accent: Color { palette.accent }

    private var heroHeight: CGFloat {
        max(220, UIScreen.main.bounds.height * 0.33)
    }

    private var displayAlbum: Album {
        guard let detail = viewModel.detail else { return album }
        return Album(
            name: detail.name,
            artist: detail.artist,
            release_date: detail.release_date,
            spotify_id: detail.spotify_id,
            image_url: detail.image_url ?? album.image_url
        )
    }

    private var catalogLinks: CatalogAlbumLinks {
        if let detail = viewModel.detail {
            return detail.catalogLinks
        }
        return CatalogAlbumLinks(
            appleMusicAlbumId: album.spotify_id,
            appleMusicURL: nil,
            spotifyAlbumId: nil,
            spotifyURL: nil
        )
    }

    private var preferredMusicService: AppUser.FeedMusicService {
        auth.currentUser?.preferredMusicService ?? .appleMusic
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                palette.background(for: colorScheme).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        heroHeader
                        detailBody
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                            .padding(.bottom, 148)
                    }
                }

                bottomActions
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }
            }
            .sheet(isPresented: $showReviewSheet) {
                AlbumReviewSheet(album: displayAlbum, onSubmitted: {
                    onReviewPosted?()
                    Task { await viewModel.load(spotifyId: album.spotify_id) }
                })
                .environmentObject(auth)
            }
            .task(id: album.spotify_id) {
                await viewModel.load(spotifyId: album.spotify_id)
            }
        }
    }

    // MARK: - Hero

    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: (viewModel.detail?.image_url ?? album.image_url).flatMap { URL(string: $0) }) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .failure:
                    Color.gray.opacity(0.3)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 40))
                                .foregroundColor(.gray)
                        )
                case .empty:
                    Color.gray.opacity(0.15)
                        .overlay(ProgressView().tint(accent))
                @unknown default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)
            .clipped()

            LinearGradient(
                colors: [Color.black.opacity(0.0), Color.black.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: heroHeight)

            VStack(alignment: .leading, spacing: 4) {
                Text(displayAlbum.name)
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(.white)
                    .lineLimit(2)
                Text(displayAlbum.artist)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(height: heroHeight)
    }

    // MARK: - Body

    private var detailBody: some View {
        VStack(alignment: .leading, spacing: 24) {
            releaseYearRow
            statsSection
            tracklistSection
        }
    }

    private var releaseYearRow: some View {
        Group {
            let year = viewModel.detail?.releaseYear ?? album.releaseYear
            if !year.isEmpty {
                Text(year)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(accent)
            }
        }
    }

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TAPIN SCORE")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            statsContent
        }
    }

    @ViewBuilder
    private var statsContent: some View {
        if viewModel.isLoading {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(accent)
                Text("Loading scores…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if let error = viewModel.loadError {
            Text(error)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.red)
        } else if let stats = viewModel.detail?.stats {
            if stats.review_count == 0 {
                Text("No TapIn reviews yet — be the first.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
            } else if let avg = stats.average_score {
                HStack(alignment: .center, spacing: 12) {
                    Text(ReviewScoreFormatting.display(avg))
                        .font(.system(size: 32, weight: .black))
                        .foregroundColor(palette.primaryText(for: colorScheme))
                    Text("/ 10 average")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                    Spacer()
                    Text(reviewCountLabel(stats.review_count))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }
            } else {
                Text(reviewCountLabel(stats.review_count))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
            }
        }
    }

    private func reviewCountLabel(_ count: Int) -> String {
        count == 1 ? "1 review" : "\(count) reviews"
    }

    private var tracklistSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TRACKLIST")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            tracklistContent
        }
    }

    @ViewBuilder
    private var tracklistContent: some View {
        if viewModel.isLoading {
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { _ in
                    trackPlaceholderRow
                    Divider().background(palette.listDivider(for: colorScheme))
                }
            }
        } else if let tracks = viewModel.detail?.tracks, !tracks.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                    AlbumTrackRow(track: track)
                    if index < tracks.count - 1 {
                        Divider().background(palette.listDivider(for: colorScheme))
                    }
                }
            }
            .padding(.vertical, 4)
            .background(palette.card(for: colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Text("Tracklist unavailable.")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(palette.secondaryText(for: colorScheme))
        }
    }

    private var trackPlaceholderRow: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4)
                .fill(palette.card(for: colorScheme))
                .frame(width: 22, height: 14)
            RoundedRectangle(cornerRadius: 4)
                .fill(palette.card(for: colorScheme))
                .frame(height: 14)
                .frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 4)
                .fill(palette.card(for: colorScheme))
                .frame(width: 36, height: 14)
        }
        .padding(.vertical, 10)
        .redacted(reason: .placeholder)
    }

    // MARK: - CTA

    private var bottomActions: some View {
        VStack(spacing: 10) {
            if catalogLinks.canOpen(preferredService: preferredMusicService) {
                Button {
                    Task {
                        await catalogLinks.open(preferredService: preferredMusicService)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.forward.square")
                        Text(CatalogAlbumLinks.openButtonTitle(preferredService: preferredMusicService))
                            .font(.system(size: 16, weight: .bold))
                    }
                    .foregroundColor(palette.primaryText(for: colorScheme))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(palette.secondaryText(for: colorScheme).opacity(0.35), lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
            }

            Button {
                showReviewSheet = true
            } label: {
                Text("Review this album")
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                colors: [
                    palette.background(for: colorScheme).opacity(0),
                    palette.background(for: colorScheme),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 48)
            .offset(y: -48),
            alignment: .top
        )
    }
}

private struct AlbumTrackRow: View {
    let track: AlbumTrack
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Text("\(track.track_number)")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .frame(width: 24, alignment: .trailing)
                .monospacedDigit()

            Text(track.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.primaryText(for: colorScheme))
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(track.formattedDuration)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

#if DEBUG
#Preview {
    AlbumDetailSheet(
        album: Album(
            name: "DAMN.",
            artist: "Kendrick Lamar",
            release_date: "2017-04-14",
            spotify_id: "preview",
            image_url: nil
        )
    )
    .environmentObject(AuthManager())
}
#endif
