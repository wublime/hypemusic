import MusicKit
import SwiftUI

enum FeedVinylStyle {
    case live
    case history
    case idle
}

struct SpinningRecordView: View {
    var style: FeedVinylStyle
    var isPlaying: Bool
    /// Artwork URL from the API (`https://` or `musicKit://` for Apple Music library tracks).
    var artworkURL: String
    /// Live MusicKit artwork when `artworkURL` is a device-local `musicKit://` link.
    var fallbackArtwork: MusicKit.Artwork? = nil
    /// 0...1 fraction through the track; drawn as a static ring around the vinyl (does not spin).
    var progressFraction: Double?
    var diameter: CGFloat = 268

    @Environment(\.appPalette) private var palette
    private var labelDiameter: CGFloat { diameter * 0.58 }
    private var ringDiameter: CGFloat { diameter + 14 }

    private var ringOpacity: Double {
        switch style {
        case .live: return 1
        case .history: return 0.45
        case .idle: return 0.3
        }
    }

    private var shouldSpin: Bool {
        style == .live && isPlaying
    }

    private var spinPeriod: Double {
        style == .history ? 48 : 12
    }

    var body: some View {
        ZStack {
            if let frac = progressFraction, style == .live {
                Circle()
                    .stroke(palette.accent.opacity(0.2 * ringOpacity), lineWidth: 3)
                    .frame(width: ringDiameter, height: ringDiameter)

                Circle()
                    .trim(from: 0, to: min(1, max(0, CGFloat(frac))))
                    .stroke(
                        palette.accent.opacity(ringOpacity),
                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                    )
                    .frame(width: ringDiameter, height: ringDiameter)
                    .rotationEffect(.degrees(-90))
            } else if style == .history {
                Circle()
                    .stroke(palette.secondaryText(for: .dark).opacity(0.25), lineWidth: 2)
                    .frame(width: ringDiameter, height: ringDiameter)
                    .overlay(
                        Image(systemName: "clock")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.secondaryText(for: .dark).opacity(0.5))
                            .offset(y: -ringDiameter / 2 + 10)
                    )
            }

            TimelineView(.animation(minimumInterval: shouldSpin ? 1 / 30 : 1, paused: false)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let degrees = shouldSpin
                    ? (t.truncatingRemainder(dividingBy: spinPeriod) / spinPeriod) * 360
                    : (style == .history ? (t.truncatingRemainder(dividingBy: 120) / 120) * 8 : 0)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(hexString: "#2A2A2C"),
                                    Color(hexString: "#0A0A0B")
                                ],
                                center: .center,
                                startRadius: 20,
                                endRadius: diameter / 2
                            )
                        )
                        .frame(width: diameter, height: diameter)
                        .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 2))
                        .opacity(style == .history ? 0.88 : 1)

                    ForEach(0..<28, id: \.self) { i in
                        Circle()
                            .stroke(Color.white.opacity(0.04), lineWidth: 0.5)
                            .frame(width: diameter * CGFloat(i) / 28, height: diameter * CGFloat(i) / 28)
                    }

                    ZStack {
                        Circle()
                            .fill(Color(hexString: "#1C1C1E"))

                        RecordLabelArtwork(
                            urlString: artworkURL,
                            usesFallbackArtwork: fallbackArtwork != nil
                        ) {
                            FeedArtworkView(
                                urlString: artworkURL,
                                fallbackArtwork: fallbackArtwork
                            )
                        }
                        .equatable()
                        .frame(width: labelDiameter, height: labelDiameter)
                        .clipShape(Circle())
                    }
                    .frame(width: labelDiameter, height: labelDiameter)
                    .overlay(
                        Circle()
                            .stroke(palette.accent.opacity(style == .live ? 0.35 : 0.15), lineWidth: 1)
                    )

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [palette.accent.opacity(0.25), Color.black.opacity(0.6)],
                                center: .center,
                                startRadius: 2,
                                endRadius: diameter * 0.12
                            )
                        )
                        .frame(width: diameter * 0.14, height: diameter * 0.14)
                }
                .rotationEffect(.degrees(degrees))
            }
            .frame(width: diameter, height: diameter)
        }
        .frame(width: ringDiameter, height: ringDiameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch style {
        case .live where isPlaying: return "Now playing, spinning record"
        case .live: return "Paused record"
        case .history: return "Last listened, record artwork"
        case .idle: return "No recent playback"
        }
    }
}

/// Artwork content that only reloads when the URL or fallback flag changes — not every animation frame.
private struct RecordLabelArtwork<Content: View>: View, Equatable {
    let urlString: String
    let usesFallbackArtwork: Bool
    @ViewBuilder let content: () -> Content

    static func == (lhs: RecordLabelArtwork, rhs: RecordLabelArtwork) -> Bool {
        lhs.urlString == rhs.urlString && lhs.usesFallbackArtwork == rhs.usesFallbackArtwork
    }

    var body: some View {
        content()
    }
}

#Preview("SpinningRecord") {
    ZStack {
        Color(hexString: "#0F0F10").ignoresSafeArea()
        SpinningRecordView(
            style: .live,
            isPlaying: true,
            artworkURL: "https://picsum.photos/seed/previewvinyl/600/600",
            progressFraction: 0.42
        )
    }
}
