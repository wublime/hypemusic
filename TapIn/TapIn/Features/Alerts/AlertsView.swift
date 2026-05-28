import SwiftUI

struct AlertsView: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var incoming: [FriendRequestDTO] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var workingRequestId: Int?
    @State private var loadGeneration = 0
    @State private var followedArtists: [FavoriteArtist] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Alerts")
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(palette.primaryText(for: colorScheme))

                if isLoading && incoming.isEmpty {
                    ProgressView()
                        .tint(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else if let errorMessage, incoming.isEmpty {
                    Text(errorMessage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.red)
                } else if incoming.isEmpty {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(palette.card(for: colorScheme))
                        .frame(height: 88)
                        .overlay(
                            Text("No new alerts")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(palette.secondaryText(for: colorScheme))
                        )
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Friend requests")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(palette.secondaryText(for: colorScheme))

                        ForEach(incoming) { request in
                            friendRequestCard(request)
                        }
                    }
                }

                if !followedArtists.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Artists you follow")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(palette.secondaryText(for: colorScheme))
                        ForEach(followedArtists) { artist in
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(palette.avatarPlaceholder(for: colorScheme))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Image(systemName: "music.mic")
                                            .foregroundColor(palette.accent)
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(palette.primaryText(for: colorScheme))
                                    Text("We'll notify you when they drop new music.")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundColor(palette.secondaryText(for: colorScheme))
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(palette.card(for: colorScheme))
                            .cornerRadius(12)
                        }
                    }
                }

                if followedArtists.isEmpty {
                    Text("Artist releases and mentions will show up here when you follow artists.")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .refreshable {
            await loadIncoming()
        }
        .task(id: auth.accessToken) {
            await loadIncoming()
        }
    }

    private func friendRequestCard(_ request: FriendRequestDTO) -> some View {
        let handle = request.requester_username.map { "@\($0)" } ?? "@user"
        let busy = workingRequestId == request.id

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                FeedFriendAvatar(
                    avatarURL: request.requester_avatar_url,
                    username: handle,
                    isLive: false,
                    size: 44
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(handle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(palette.primaryText(for: colorScheme))
                        .lineLimit(1)
                    Text("wants to be friends")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button {
                    respond(to: request, accept: false)
                } label: {
                    Text("Decline")
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(palette.card(for: colorScheme))
                        .clipShape(Capsule())
                }
                .disabled(busy)

                Button {
                    respond(to: request, accept: true)
                } label: {
                    Text("Accept")
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(palette.accent)
                        .clipShape(Capsule())
                }
                .disabled(busy)
            }
        }
        .padding(14)
        .background(palette.card(for: colorScheme))
        .cornerRadius(12)
    }

    private func loadIncoming() async {
        guard let token = auth.accessToken else {
            incoming = []
            followedArtists = []
            errorMessage = "Sign in to see alerts"
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        if incoming.isEmpty {
            isLoading = true
        }
        defer {
            if generation == loadGeneration {
                isLoading = false
            }
        }
        do {
            async let requests = API.shared.fetchIncomingFriendRequests(token: token)
            async let followed = API.shared.fetchFollowedArtists(token: token)
            let results = try await requests
            let artists = try await followed
            guard generation == loadGeneration, !Task.isCancelled else { return }
            incoming = results
            followedArtists = artists
            errorMessage = nil
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if Self.isCancellation(error) {
                return
            }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Pull-to-refresh cancels the in-flight `.task` request — not a real failure.
    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns: NSError
        if let apiError = error as? APIError, case .transport(let underlying) = apiError {
            ns = underlying as NSError
        } else {
            ns = error as NSError
        }
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    private func respond(to request: FriendRequestDTO, accept: Bool) {
        guard let token = auth.accessToken else { return }
        workingRequestId = request.id
        Task {
            defer { workingRequestId = nil }
            do {
                if accept {
                    _ = try await API.shared.acceptFriendRequest(token: token, requestId: request.id)
                } else {
                    _ = try await API.shared.declineFriendRequest(token: token, requestId: request.id)
                }
                await MainActor.run {
                    incoming.removeAll { $0.id == request.id }
                }
            } catch {
                guard !Self.isCancellation(error) else { return }
                await MainActor.run {
                    errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }
}
