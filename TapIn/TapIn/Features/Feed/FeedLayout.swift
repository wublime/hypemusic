import CoreGraphics

/// Shared layout constants for the Tap In reel feed and floating tab bar.
enum FeedLayout {
    static let tabBarContentHeight: CGFloat = 64
    static let tabBarHorizontalInset: CGFloat = 20
    static let tabBarBottomPadding: CGFloat = 8
    static let searchButtonProtrusion: CGFloat = 12
    static let centerButtonDiameter: CGFloat = 62
    static let searchButtonIconSize: CGFloat = 24
    static let actionBarBottomPadding: CGFloat = 20

    /// Total height reserved for the floating tab bar + raised search button.
    static var bottomChromeHeight: CGFloat {
        tabBarContentHeight + tabBarBottomPadding + searchButtonProtrusion
    }

    /// Bottom spacing for feed action buttons. Tab bar clearance comes from
    /// `ContentView`'s `.safeAreaInset(edge: .bottom)` — do not add `bottomChromeHeight` here.
    static var actionBarChromePadding: CGFloat {
        actionBarBottomPadding
    }
}
