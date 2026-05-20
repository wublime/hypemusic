//
//  TapInApp.swift
//  TapIn
//
//  Created by jacob hancock on 3/8/26.
//

import SwiftUI

@main
struct TapInApp: App {
    @StateObject private var auth = AuthManager()
    @AppStorage(ThemePreference.storageKey) private var themePreferenceRaw = ThemePreference.dark.rawValue
    @AppStorage(PalettePreference.storageKey) private var paletteRaw = PalettePreference.tapIn.rawValue

    private var preferredColorScheme: ColorScheme? {
        (ThemePreference(rawValue: themePreferenceRaw) ?? .dark).resolvedColorScheme
    }

    private var appPalette: AppPalette {
        AppPalette(preference: PalettePreference.fromStored(paletteRaw))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environment(\.appPalette, appPalette)
                .preferredColorScheme(preferredColorScheme)
                .task { await auth.bootstrap() }
        }
    }
}
