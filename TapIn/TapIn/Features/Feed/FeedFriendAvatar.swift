import SwiftUI

struct FeedFriendAvatar: View {
    let avatarURL: String?
    let username: String
    let isLive: Bool
    var size: CGFloat = 36

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            avatarImage
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(palette.accent.opacity(isLive ? 0.9 : 0.25), lineWidth: isLive ? 2 : 1)
                )

            if isLive {
                Circle()
                    .fill(Color.green)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }
        }
    }

    @ViewBuilder
    private var avatarImage: some View {
        if let resolved = resolvedURL {
            AsyncImage(url: resolved) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    initialsPlaceholder
                }
            }
        } else {
            initialsPlaceholder
        }
    }

    private var initialsPlaceholder: some View {
        ZStack {
            palette.card(for: colorScheme)
            Text(initials)
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundColor(palette.accent)
        }
    }

    private var resolvedURL: URL? {
        guard let raw = avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw)
        }
        return URL(string: raw, relativeTo: APIConfig.baseURL)?.absoluteURL ?? URL(string: raw)
    }

    private var initials: String {
        let stripped = username.replacingOccurrences(of: "@", with: "")
        let parts = stripped.prefix(2).uppercased()
        return String(parts)
    }
}
