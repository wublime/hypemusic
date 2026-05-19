import SwiftUI

/// Choose Spotify vs Apple Music for live playback on the Hype Feed when both are linked.
struct HypeFeedPreferenceSheet: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var selection: String = "spotify"
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Friends see what you play on the Hype Feed. Pick which linked account we use for your live row.")
                    .font(.system(size: 14))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)

                Picker("Hype Feed preference", selection: $selection) {
                    Text("Spotify").tag("spotify")
                    Text("Apple Music").tag("apple_music")
                }
                .pickerStyle(.segmented)

                Button {
                    save()
                } label: {
                    Group {
                        if isSaving {
                            ProgressView()
                                .tint(.black)
                        } else {
                            Text("Save")
                                .font(.system(size: 15, weight: .bold))
                        }
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(palette.accent)
                    .cornerRadius(10)
                }
                .disabled(isSaving)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.red)
                }

                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.background(for: colorScheme))
            .navigationTitle("Hype Feed preference")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(palette.accent)
                }
            }
            .toolbarBackground(palette.background(for: colorScheme), for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            .onAppear {
                selection = auth.currentUser?.primary_music_service ?? "spotify"
            }
        }
    }

    private func save() {
        errorMessage = nil
        isSaving = true
        Task {
            do {
                try await auth.setPreferredMusicService(selection)
                await MainActor.run {
                    isSaving = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
