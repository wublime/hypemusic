import SwiftUI

/// Shared score slider and review text for album and song review sheets.
struct ReviewComposerForm: View {
    @Binding var scoreTenths: Double
    @Binding var bodyText: String
    var bodyFocused: FocusState<Bool>.Binding

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var accent: Color { palette.accent }

    private var displayScore: Double {
        if scoreTenths <= 0 { return 0 }
        if scoreTenths >= 100 { return 10 }
        return (scoreTenths / 10).rounded(toPlaces: 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ratingSection
            reviewBodySection
        }
    }

    private var ratingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR SCORE")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            HStack(alignment: .center) {
                Text(ReviewScoreFormatting.display(displayScore))
                    .font(.system(size: 44, weight: .black))
                    .foregroundColor(palette.primaryText(for: colorScheme))
                Text("/ 10")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(palette.secondaryText(for: colorScheme))
                    .padding(.top, 10)
                Spacer()
                ScoreBadge(score: displayScore)
            }

            Slider(value: $scoreTenths, in: 0 ... 100, step: 1)
                .tint(accent)

            HStack {
                Text("0")
                Spacer()
                Text("10")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(palette.secondaryText(for: colorScheme))
        }
        .padding(16)
        .background(palette.card(for: colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var reviewBodySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR REVIEW")
                .font(.system(size: 11, weight: .black))
                .tracking(1.2)
                .foregroundColor(palette.secondaryText(for: colorScheme))

            Text("Share what stood out — production, lyrics, how it hits on repeat listens, anything.")
                .font(.system(size: 13))
                .foregroundColor(palette.secondaryText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $bodyText)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 160)
                .padding(12)
                .background(palette.textFieldFill(for: colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .foregroundColor(palette.primaryText(for: colorScheme))
                .focused(bodyFocused)
        }
    }
}

enum ReviewScoreFormatting {
    static func display(_ score: Double) -> String {
        if score == 0 || score == 10 {
            return String(format: "%.0f", score)
        }
        return String(format: "%.1f", score)
    }

    static func badge(_ score: Double) -> String {
        "\(display(score))/10"
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
