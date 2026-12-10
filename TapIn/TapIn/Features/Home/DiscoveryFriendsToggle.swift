import SwiftUI

struct DiscoveryFriendsToggle: View {
    /// 0 = Discovery, 1 = Friends (independent of the bottom tab bar).
    @Binding var discoveryFriendsMode: Int
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @Namespace private var namespace

    private let options = ["Discovery", "Friends"]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let selected = discoveryFriendsMode == index
                Text(options[index])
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
                                .matchedGeometryEffect(id: "discoveryFriendsMode", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard discoveryFriendsMode != index else { return }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            discoveryFriendsMode = index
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
