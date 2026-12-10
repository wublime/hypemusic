import SwiftUI

/// Compact Popular / Following switch for the DROPPING SOON carousel.
struct DroppingSoonModeToggle: View {
    /// `popular` or `following`
    @Binding var mode: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @Namespace private var namespace

    private let options: [(id: String, title: String)] = [
        ("popular", "Popular"),
        ("following", "Following"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.id) { option in
                let selected = mode == option.id
                Text(option.title)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(
                        selected
                            ? palette.primaryText(for: colorScheme)
                            : palette.secondaryText(for: colorScheme)
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(palette.togglePill(for: colorScheme))
                                .matchedGeometryEffect(id: "droppingSoonMode", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard mode != option.id else { return }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            mode = option.id
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(palette.toggleTrack(for: colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(palette.tabBarTopHairline(for: colorScheme), lineWidth: 1)
        )
    }
}
