import SwiftUI

/// Segmented control + save for `primary_music_service` when Spotify and Apple Music are both linked.
struct PreferredMusicServiceSection: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @Binding var errorMessage: String?
    @State private var selection: String = "spotify"
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preferred service")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.primaryText(for: colorScheme))

            Text("Tap In shows what you're playing on this service. Later it will also power your personal library.")
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            Picker("Preferred service", selection: $selection) {
                Text("Spotify").tag("spotify")
                Text("Apple Music").tag("apple_music")
            }
            .pickerStyle(.segmented)

            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 8) {
                    if isSaving {
                        ProgressView().tint(.black).scaleEffect(0.85)
                    }
                    Text(saveButtonTitle)
                        .font(.system(size: 15, weight: .bold))
                }
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(palette.accent)
                .cornerRadius(10)
                .opacity(isSaveDisabled ? 0.45 : 1)
            }
            .disabled(isSaveDisabled || isSaving)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card(for: colorScheme))
        .cornerRadius(14)
        .onAppear { syncSelectionFromUser() }
        .onChange(of: auth.currentUser?.primary_music_service) { _, _ in
            syncSelectionFromUser()
        }
    }

    private var saveButtonTitle: String {
        auth.currentUser?.primary_music_service == selection ? "Saved" : "Set preferred service"
    }

    private var isSaveDisabled: Bool {
        auth.currentUser?.primary_music_service == selection
    }

    private func syncSelectionFromUser() {
        if let pref = auth.currentUser?.primary_music_service,
           pref == "spotify" || pref == "apple_music" {
            selection = pref
            return
        }
        selection = auth.currentUser?.spotify_connected == true ? "spotify" : "apple_music"
    }

    private func save() async {
        errorMessage = nil
        isSaving = true
        defer { isSaving = false }
        do {
            try await auth.setPreferredMusicService(selection)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
