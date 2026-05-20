import SwiftUI

/// Persisted accent/surface palette layered under ``ThemePreference`` (light/dark/system).
enum PalettePreference: String, CaseIterable, Identifiable {
    /// Default Tap In chrome; mirrors ``TapInPalette``.
    case tapIn
    /// Violet-tinted dark UI with a soft lavender accent.
    case nocturne
    /// Teal-forward coastal palette with cool neutrals.
    case coastal

    static let storageKey = "palettePreference"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tapIn: return "Tap In"
        case .nocturne: return "Nocturne"
        case .coastal: return "Coastal"
        }
    }

    /// Reads persisted palette, including legacy ``hype`` raw value from earlier builds.
    static func fromStored(_ raw: String) -> PalettePreference {
        if raw == "hype" { return .tapIn }
        return PalettePreference(rawValue: raw) ?? .tapIn
    }
}
