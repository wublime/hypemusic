import SwiftUI

/// Small label showing which music service powers a feed row.
struct MusicServiceBadge: View {
    let service: AppUser.FeedMusicService
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            Circle()
                .fill(brandColor)
                .frame(width: compact ? 6 : 7, height: compact ? 6 : 7)
            Text(service.displayName)
                .font(.system(size: compact ? 10 : 11, weight: .bold))
                .foregroundColor(brandColor)
        }
        .padding(.horizontal, compact ? 8 : 10)
        .padding(.vertical, compact ? 4 : 5)
        .background(brandColor.opacity(0.15))
        .clipShape(Capsule())
        .accessibilityLabel("Listening on \(service.displayName)")
    }

    private var brandColor: Color {
        switch service {
        case .spotify: return Color(hexString: "#1DB954")
        case .appleMusic: return Color(hexString: "#FA243C")
        }
    }
}
