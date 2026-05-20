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

                Text("Artist releases and mentions will show up here later.")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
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

        return HStack(spacing: 12) {
            Circle()
                .fill(palette.avatarPlaceholder(for: colorScheme))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: "person.fill")
                        .foregroundColor(.gray)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(handle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                Text("wants to be friends")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    respond(to: request, accept: false)
                } label: {
                    Text("Decline")
                        .font(.system(size: 12, weight: .bold))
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
            let results = try await API.shared.fetchIncomingFriendRequests(token: token)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            incoming = results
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
