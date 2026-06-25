//
//  AppSettings.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Codable snapshot of the user's app-level preferences.
//  Persisted via UserDefaults by `SettingsViewModel`.
//
//  NOTE: The `colorScheme` mapping for `ThemeMode` lives in
//  `Helpers/PlatformColors.swift` to keep this file spec-pure
//  and free of SwiftUI imports.
//
//  Both the enum and the struct are `Sendable` so they can be
//  encoded/decoded from any isolation domain (Swift 6 strict
//  concurrency).
//

import Foundation

enum ThemeMode: String, CaseIterable, Codable, Sendable {
    case system
    case light
    case dark

    /// User-facing label for pickers. Uses i18n keys so the label
    /// appears in the user's selected language.
    var displayName: String {
        switch self {
        case .system: return NSLocalizedString("settings.theme.system", comment: "")
        case .light:  return NSLocalizedString("settings.theme.light", comment: "")
        case .dark:   return NSLocalizedString("settings.theme.dark", comment: "")
        }
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var theme: ThemeMode = .system
    var language: String = "en"
    var pushEnabled: Bool = true

    static let `default` = AppSettings()
}
