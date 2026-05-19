import SwiftUI

/// Link Spotify and Apple Music. Feed source preference lives under Profile → Hype Feed preference.
struct MusicServicesConnectSheet: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var isWorking = false
    @State private var errorMessage: String?

    private var user: AppUser? { auth.currentUser }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Link Spotify or Apple Music so friends can see your live playback on the Hype Feed.")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)

                    if user?.spotify_connected == true, user?.apple_music_connected == true {
                        Text("Both are linked — set which one powers your feed under Profile → Hype Feed preference.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(palette.secondaryText(for: colorScheme))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.card(for: colorScheme))
                            .cornerRadius(12)
                    }

                    connectButton(
                        title: "Spotify",
                        connected: user?.spotify_connected == true,
                        color: Color(hexString: "#1DB954")
                    ) {
                        connectSpotify()
                    }

                    connectButton(
                        title: "Apple Music",
                        connected: user?.apple_music_connected == true,
                        color: Color(hexString: "#FA243C")
                    ) {
                        connectAppleMusic()
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.red)
                    }
                }
                .padding(20)
            }
            .background(palette.background(for: colorScheme))
            .navigationTitle("Music services")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundColor(palette.accent)
                }
            }
            .toolbarBackground(palette.background(for: colorScheme), for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            .disabled(isWorking)
        }
    }

    private func connectButton(
        title: String,
        connected: Bool,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .bold))
                    Text(connected ? "Connected" : "Tap to connect")
                        .font(.system(size: 12, weight: .medium))
                        .opacity(0.85)
                }
                Spacer()
                if connected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                }
            }
            .foregroundColor(.white)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background(color)
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
    }

    private func connectSpotify() {
        errorMessage = nil
        isWorking = true
        SpotifyOAuth.start(auth: auth) { result in
            isWorking = false
            switch result {
            case .success:
                errorMessage = nil
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
    }

    private func connectAppleMusic() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                try await auth.connectAppleMusic()
                await MainActor.run {
                    isWorking = false
                    errorMessage = nil
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

}
