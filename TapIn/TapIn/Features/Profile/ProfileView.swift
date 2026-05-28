import PhotosUI
import SwiftUI
import UIKit

struct ProfileView: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var showMusicServices = false
    @State private var showThemes = false
    @State private var showMyStats = false
    @State private var showSignOutConfirm = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var pendingAvatarImage: UIImage?
    @State private var isUploadingAvatar = false
    @State private var avatarError: String?
    @State private var favoriteArtists: [FavoriteArtist] = []
    @State private var selectedFavoriteArtist: Artist?

    private var user: AppUser? { auth.currentUser }

    private var bothMusicServicesConnected: Bool {
        user?.spotify_connected == true && user?.apple_music_connected == true
    }

    private var musicServicesSubtitle: String? {
        guard bothMusicServicesConnected else { return nil }
        switch user?.primary_music_service {
        case "apple_music": return "Preferred: Apple Music"
        case "spotify": return "Preferred: Spotify"
        default: return "Set preferred service"
        }
    }

    private var hasRemoteAvatar: Bool {
        user?.avatar_url.map { !$0.isEmpty } ?? false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Profile")
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(palette.primaryText(for: colorScheme))

                profileHeader

                if let avatarError {
                    Text(avatarError)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.red)
                }

                if let genres = user?.favorite_genres, !genres.isEmpty {
                    genresRow(genres)
                }

                if !favoriteArtists.isEmpty {
                    favoriteArtistsSection
                }

                VStack(spacing: 10) {
                    profileRowButton(
                        title: "Music services",
                        subtitle: musicServicesSubtitle,
                        systemImage: "music.note"
                    ) {
                        showMusicServices = true
                    }
                    profileRowButton(title: "Themes", systemImage: "paintpalette") {
                        showThemes = true
                    }
                    profileRowButton(title: "Your stats", systemImage: "chart.bar.fill") {
                        showMyStats = true
                    }
                    profileRow(title: "Settings", systemImage: "gearshape.fill")
                    profileRow(title: "Lists", systemImage: "list.star")

                    Button {
                        showSignOutConfirm = true
                    } label: {
                        HStack {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.red)
                                .frame(width: 28)
                            Text("Sign out")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.red)
                            Spacer()
                        }
                        .padding(14)
                        .background(palette.card(for: colorScheme))
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .sheet(isPresented: $showMusicServices) {
            MusicServicesConnectSheet()
                .environmentObject(auth)
        }
        .sheet(isPresented: $showThemes) {
            ThemeSettingsSheet()
        }
        .sheet(isPresented: $showMyStats) {
            MyStatsSheet()
                .environmentObject(auth)
        }
        .sheet(item: $selectedFavoriteArtist, onDismiss: {
            Task { await loadFavoriteArtists() }
        }) { artist in
            ArtistDetailSheet(artist: artist)
                .environmentObject(auth)
        }
        .task(id: auth.accessToken) {
            await loadFavoriteArtists()
        }
        .confirmationDialog("Sign out?", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { auth.signOut() }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await handleSelectedPhoto(item) }
        }
    }

    // MARK: - Subviews

    private var profileHeader: some View {
        HStack(spacing: 16) {
            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                profileAvatar
            }
            .disabled(isUploadingAvatar)
            .contextMenu {
                if hasRemoteAvatar || pendingAvatarImage != nil {
                    Button("Remove photo", role: .destructive) {
                        Task { await removeAvatar() }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(user?.username.map { "@\($0)" } ?? "@you")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                if let email = user?.email {
                    Text(email)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }
                Text("Tap photo to change")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                HStack(spacing: 6) {
                    badge(label: "Spotify", connected: user?.spotify_connected ?? false)
                    badge(label: "Apple Music", connected: user?.apple_music_connected ?? false)
                }
                .padding(.top, 2)
            }
            Spacer()
        }
    }

    private var profileAvatar: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let pendingAvatarImage {
                    Image(uiImage: pendingAvatarImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else if let urlString = user?.avatar_url, let url = URL(string: urlString) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                        case .failure:
                            avatarPlaceholder
                        case .empty:
                            avatarPlaceholder
                                .overlay(ProgressView())
                        @unknown default:
                            avatarPlaceholder
                        }
                    }
                } else {
                    avatarPlaceholder
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(Circle())

            if isUploadingAvatar {
                Circle()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 72, height: 72)
                    .overlay(ProgressView().tint(.white))
            }

            Circle()
                .fill(palette.accent)
                .frame(width: 26, height: 26)
                .overlay(
                    Image(systemName: "camera.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                )
                .offset(x: 2, y: 2)
        }
    }

    private var avatarPlaceholder: some View {
        Circle()
            .fill(palette.avatarPlaceholder(for: colorScheme))
            .overlay(
                Image(systemName: "person.fill")
                    .font(.system(size: 32))
                    .foregroundColor(.gray)
            )
    }

    private func badge(label: String, connected: Bool) -> some View {
        Text(connected ? "\(label) ✓" : label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(connected ? .black : palette.secondaryText(for: colorScheme))
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(connected ? palette.accent : palette.card(for: colorScheme))
            .cornerRadius(6)
    }

    private func genresRow(_ genres: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your genres")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondaryText(for: colorScheme))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(genres, id: \.self) { g in
                        Text(labelFor(genre: g))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.primaryText(for: colorScheme))
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(palette.card(for: colorScheme))
                            .cornerRadius(14)
                    }
                }
            }
        }
    }

    private func labelFor(genre id: String) -> String {
        GenreCatalog.all.first(where: { $0.id == id })?.label ?? id.capitalized
    }

    private var favoriteArtistsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Favorite artists")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondaryText(for: colorScheme))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(favoriteArtists) { item in
                        Button {
                            selectedFavoriteArtist = item.asArtist
                        } label: {
                            VStack(spacing: 6) {
                                AsyncImage(url: item.image_url.flatMap { URL(string: $0) }) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().aspectRatio(contentMode: .fill)
                                    default:
                                        Circle()
                                            .fill(palette.avatarPlaceholder(for: colorScheme))
                                            .overlay(
                                                Image(systemName: "person.fill")
                                                    .foregroundColor(.gray)
                                            )
                                    }
                                }
                                .frame(width: 64, height: 64)
                                .clipShape(Circle())
                                Text(item.name)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(palette.primaryText(for: colorScheme))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadFavoriteArtists() async {
        guard let token = auth.accessToken, !token.isEmpty else {
            favoriteArtists = []
            return
        }
        do {
            favoriteArtists = try await API.shared.fetchFavoriteArtists(token: token)
        } catch {
            print("[ProfileView] favorite artists failed: \(error)")
        }
    }

    private func profileRow(title: String, systemImage: String) -> some View {
        HStack {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(palette.accent)
                .frame(width: 28)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(palette.primaryText(for: colorScheme))
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondaryText(for: colorScheme))
        }
        .padding(14)
        .background(palette.card(for: colorScheme))
        .cornerRadius(12)
    }

    private func profileRowButton(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(palette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.primaryText(for: colorScheme))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(palette.secondaryText(for: colorScheme))
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
            }
            .padding(14)
            .background(palette.card(for: colorScheme))
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Avatar actions

    private func handleSelectedPhoto(_ item: PhotosPickerItem) async {
        avatarError = nil
        isUploadingAvatar = true
        defer {
            isUploadingAvatar = false
            selectedPhoto = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let jpeg = resizedJPEGData(from: image) else {
                avatarError = "Could not read that photo. Try another image."
                return
            }
            pendingAvatarImage = image
            _ = try await auth.uploadAvatar(jpegData: jpeg)
            pendingAvatarImage = nil
        } catch {
            pendingAvatarImage = nil
            avatarError = (error as? LocalizedError)?.errorDescription ?? "Could not update profile photo."
            print("[ProfileView] avatar upload failed: \(error)")
        }
    }

    private func removeAvatar() async {
        avatarError = nil
        isUploadingAvatar = true
        defer { isUploadingAvatar = false }
        do {
            pendingAvatarImage = nil
            _ = try await auth.removeAvatar()
        } catch {
            avatarError = (error as? LocalizedError)?.errorDescription ?? "Could not remove profile photo."
            print("[ProfileView] avatar remove failed: \(error)")
        }
    }

    private func resizedJPEGData(from image: UIImage, maxDimension: CGFloat = 512, quality: CGFloat = 0.82) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
        return resized.jpegData(compressionQuality: quality)
    }
}

#Preview {
    ProfileView().environmentObject(AuthManager())
}
