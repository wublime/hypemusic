import SwiftUI

/// Write an album review from a Spotify search result.
struct AlbumReviewSheet: View {
    let album: Album
    var onSubmitted: (() -> Void)?

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var scoreTenths: Double = 80
    @State private var bodyText = ""
    @State private var isSubmitting = false
    @State private var alertMessage: String?
    @State private var alertWasSuccess = false

    @FocusState private var bodyFocused: Bool

    private var accent: Color { palette.accent }

    private var displayScore: Double {
        if scoreTenths <= 0 { return 0 }
        if scoreTenths >= 100 { return 10 }
        return (scoreTenths / 10).rounded(toPlaces: 1)
    }

    private var canSubmit: Bool {
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && auth.accessToken != nil
            && !isSubmitting
    }

    var body: some View {
        NavigationStack {
            ZStack {
                palette.background(for: colorScheme).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        albumHeader
                        ratingSection
                        reviewBodySection
                    }
                    .padding(20)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") { Task { await submit() } }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(canSubmit ? accent : palette.secondaryText(for: colorScheme))
                        .disabled(!canSubmit)
                }
            }
            .alert(alertWasSuccess ? "Posted" : "Couldn't post", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {
                    if alertWasSuccess {
                        onSubmitted?()
                        dismiss()
                    }
                }
            } message: {
                Text(alertMessage ?? "")
            }
            .onAppear { bodyFocused = true }
        }
    }

    private var albumHeader: some View {
        HStack(spacing: 14) {
            AsyncImage(url: album.image_url.flatMap { URL(string: $0) }) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                case .failure, .empty:
                    Color.gray.opacity(0.25)
                        .overlay(
                            Image(systemName: "music.note")
                                .foregroundColor(palette.secondaryText(for: colorScheme))
                        )
                @unknown default:
                    EmptyView()
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(album.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                    .lineLimit(2)
                Text(album.artist)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .lineLimit(1)
                if !album.releaseYear.isEmpty {
                    Text(album.releaseYear)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(accent)
                }
            }
        }
    }

    private var ratingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR SCORE")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            HStack(alignment: .center) {
                Text(ReviewScoreFormatting.display(displayScore))
                    .font(.system(size: 44, weight: .black))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                Text("/ 10")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .padding(.top, 10)
                Spacer()
                ScoreBadge(score: displayScore)
            }

            Slider(value: $scoreTenths, in: 0 ... 100, step: 1)
                .tint(accent)

            HStack {
                Text("0")
                Spacer()
                Text("10")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(palette.secondaryText(for: colorScheme))
        }
        .padding(16)
        .background(palette.card(for: colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var reviewBodySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR REVIEW")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            Text("Share what stood out — production, lyrics, how it hits on repeat listens, anything.")
                .font(.system(size: 13))
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $bodyText)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 160)
                .padding(12)
                .background(palette.textFieldFill(for: colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .foregroundColor(palette.primaryText(for: colorScheme))
                .focused($bodyFocused)
        }
    }

    @MainActor
    private func submit() async {
        guard let token = auth.accessToken else {
            alertWasSuccess = false
            alertMessage = "Sign in to post a review."
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }

        let body = ReviewCreateBody(
            spotify_album_id: album.spotify_id,
            album_title: album.name,
            artist_name: album.artist,
            image_url: album.image_url,
            release_date: album.release_date,
            score: displayScore,
            body: bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        do {
            _ = try await API.shared.createReview(token: token, body: body)
            alertWasSuccess = true
            alertMessage = "Your review is live on the home feed."
        } catch {
            alertWasSuccess = false
            alertMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

enum ReviewScoreFormatting {
    static func display(_ score: Double) -> String {
        if score == 0 || score == 10 {
            return String(format: "%.0f", score)
        }
        return String(format: "%.1f", score)
    }

    static func badge(_ score: Double) -> String {
        "\(display(score))/10"
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}

#if DEBUG
#Preview {
    AlbumReviewSheet(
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
