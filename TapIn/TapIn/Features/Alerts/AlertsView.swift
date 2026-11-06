import SwiftUI

private enum AlertsSegment: String, CaseIterable, Identifiable {
    case drops
    case activity

    var id: String { rawValue }

    var label: String {
        switch self {
        case .drops: return "Drops"
        case .activity: return "Activity"
        }
    }
}

struct AlertsView: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    @State private var incoming: [FriendRequestDTO] = []
    @State private var dropAlerts: [AlertDTO] = []
    @State private var activityAlerts: [AlertDTO] = []
    @State private var segment: AlertsSegment = .drops
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var workingRequestId: Int?
    @State private var loadGeneration = 0

    private var currentAlerts: [AlertDTO] {
        switch segment {
        case .drops: return dropAlerts
        case .activity: return activityAlerts
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Alerts")
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(palette.primaryText(for: colorScheme))

                friendRequestsSection
                segmentPicker
                alertsSection
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .refreshable {
            await loadAll()
        }
        .task(id: auth.accessToken) {
            await loadAll()
        }
    }

    @ViewBuilder
    private var friendRequestsSection: some View {
        if !incoming.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Friend requests")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.secondaryText(for: colorScheme))

                ForEach(incoming) { request in
                    friendRequestCard(request)
                }
            }
        }
    }

    private var segmentPicker: some View {
        HStack(spacing: 8) {
            ForEach(AlertsSegment.allCases) { item in
                segmentButton(for: item)
            }
        }
        .padding(.bottom, 4)
    }

    private func segmentButton(for item: AlertsSegment) -> some View {
        let isActive = segment == item
        return Button {
            segment = item
        } label: {
            Text(item.label)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(isActive ? .black : palette.secondaryText(for: colorScheme))
                .padding(.vertical, 8)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .background(
                    Capsule()
                        .fill(isActive ? palette.accent : palette.card(for: colorScheme))
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var alertsSection: some View {
        if isLoading && currentAlerts.isEmpty && incoming.isEmpty {
            ProgressView()
                .tint(palette.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else if let errorMessage, currentAlerts.isEmpty && incoming.isEmpty {
            Text(errorMessage)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.red)
        } else if currentAlerts.isEmpty {
            RoundedRectangle(cornerRadius: 12)
                .fill(palette.card(for: colorScheme))
                .frame(height: 88)
                .overlay(
                    Text(emptyMessage)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                )
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(currentAlerts) { alert in
                    alertCard(alert)
                }
            }
        }
    }

    private var emptyMessage: String {
        switch segment {
        case .drops:
            return "No drops yet. Follow artists to get notified when they release new music."
        case .activity:
            return "No activity yet. Likes and comments on your reviews will show up here."
        }
    }

    private func alertCard(_ alert: AlertDTO) -> some View {
        let canOpen = alert.resolvedType == .artistRelease
            && AlertMusicLinks.canOpenRelease(
                alert: alert,
                preferredService: auth.currentUser?.preferredMusicService
            )

        return Button {
            Task { await handleAlertTap(alert) }
        } label: {
            HStack(spacing: 12) {
                alertArtwork(alert)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(alert.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(palette.primaryText(for: colorScheme))
                            .lineLimit(2)
                        if alert.isUnread {
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 7, height: 7)
                        }
                    }
                    Text(alert.body)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if canOpen {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(palette.accent)
                }
            }
            .padding(14)
            .background(palette.card(for: colorScheme))
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
        .disabled(alert.resolvedType == .artistRelease && !canOpen)
    }

    @ViewBuilder
    private func alertArtwork(_ alert: AlertDTO) -> some View {
        if let urlString = alert.artwork_url,
           let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    placeholderArtwork
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else if alert.resolvedType == .socialLike || alert.resolvedType == .socialComment {
            FeedFriendAvatar(
                avatarURL: alert.actor_avatar_url,
                username: alert.actor_username.map { "@\($0)" } ?? "@user",
                isLive: false,
                size: 48
            )
        } else {
            placeholderArtwork
        }
    }

    private var placeholderArtwork: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(palette.avatarPlaceholder(for: colorScheme))
            .frame(width: 48, height: 48)
            .overlay(
                Image(systemName: "music.note")
                    .foregroundColor(palette.accent)
            )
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

    private func handleAlertTap(_ alert: AlertDTO) async {
        guard let token = auth.accessToken else { return }
        if alert.resolvedType == .artistRelease {
            await AlertMusicLinks.openRelease(
                alert: alert,
                preferredService: auth.currentUser?.preferredMusicService
            )
        }
        guard alert.isUnread else { return }
        do {
            let updated = try await API.shared.markAlertRead(token: token, alertId: alert.id)
            await MainActor.run {
                applyReadAlert(updated)
            }
        } catch {
            guard !Self.isCancellation(error) else { return }
        }
    }

    private func applyReadAlert(_ updated: AlertDTO) {
        if let idx = dropAlerts.firstIndex(where: { $0.id == updated.id }) {
            dropAlerts[idx] = updated
        }
        if let idx = activityAlerts.firstIndex(where: { $0.id == updated.id }) {
            activityAlerts[idx] = updated
        }
    }

    private func loadAll() async {
        guard let token = auth.accessToken else {
            incoming = []
            dropAlerts = []
            activityAlerts = []
            errorMessage = "Sign in to see alerts"
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        if incoming.isEmpty && dropAlerts.isEmpty && activityAlerts.isEmpty {
            isLoading = true
        }
        defer {
            if generation == loadGeneration {
                isLoading = false
            }
        }
        do {
            async let requests = API.shared.fetchIncomingFriendRequests(token: token)
            async let drops = API.shared.fetchAlerts(token: token, types: [.artistRelease])
            async let activity = API.shared.fetchAlerts(
                token: token,
                types: [.socialLike, .socialComment]
            )
            let results = try await (requests, drops, activity)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            incoming = results.0
            dropAlerts = results.1
            activityAlerts = results.2
            errorMessage = nil
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if Self.isCancellation(error) {
                return
            }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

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
