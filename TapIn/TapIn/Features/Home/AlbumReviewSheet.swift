import SwiftUI

/// Write an album review from a Spotify search result.
struct AlbumReviewSheet: View {
    let album: Album
    var onSubmitted: (() -> Void)?

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var scoreTenths: Double = 50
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
                        ReviewComposerForm(
                            scoreTenths: $scoreTenths,
                            bodyText: $bodyText,
                            bodyFocused: $bodyFocused
                        )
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

    @MainActor
    private func submit() async {
        guard let token = auth.accessToken else {
            alertWasSuccess = false
            alertMessage = "Sign in to post a review."
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }

        let body = ReviewCreateBody.album(
            album: album,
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
