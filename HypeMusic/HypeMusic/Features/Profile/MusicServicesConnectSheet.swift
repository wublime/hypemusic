import SwiftUI

/// Link Spotify / Apple Music and choose which powers the Hype Feed when both are connected.
struct MusicServicesConnectSheet: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var preferredSelection: String = "spotify"

    private var user: AppUser? { auth.currentUser }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Link a music account so friends can see what you are playing on the Hype Feed. When both are connected, pick which service powers your feed.")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)

                    if user?.needsPreferredServiceChoice == true {
                        preferredServiceSection
                    } else if let pref = user?.primary_music_service {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(palette.accent)
                            Text("Hype Feed uses \(pref == "spotify" ? "Spotify" : "Apple Music")")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.primaryText(for: colorScheme))
                        }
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
            .onAppear {
                preferredSelection = user?.primary_music_service ?? "spotify"
            }
        }
    }

    private var preferredServiceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preferred for Hype Feed")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(palette.primaryText(for: colorScheme))
            Text("You have both services linked. Choose which one we use for your live playback.")
                .font(.system(size: 13))
                .foregroundColor(palette.secondaryText(for: colorScheme))

            Picker("Preferred service", selection: $preferredSelection) {
                Text("Spotify").tag("spotify")
                Text("Apple Music").tag("apple_music")
            }
            .pickerStyle(.segmented)

            Button {
                savePreferred()
            } label: {
                Text("Save preference")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(palette.accent)
                    .cornerRadius(10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card(for: colorScheme))
        .cornerRadius(12)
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
                preferredSelection = auth.currentUser?.primary_music_service ?? preferredSelection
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
                    preferredSelection = auth.currentUser?.primary_music_service ?? preferredSelection
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func savePreferred() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                try await auth.setPreferredMusicService(preferredSelection)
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
