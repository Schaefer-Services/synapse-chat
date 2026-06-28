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
//  Both the enum and the struct are `nonisolated` to opt out
//  of MainActor default isolation — see `UserInfo.swift` for
//  the rationale.
//

import Foundation

nonisolated enum ThemeMode: String, CaseIterable, Codable, Sendable {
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

nonisolated struct AppSettings: Codable, Equatable, Sendable {
    var theme: ThemeMode = .system
    var language: String = "en"
    var pushEnabled: Bool = true

    static let `default` = AppSettings()

    /// Explicit memberwise initializer. Defining `init(from:)` below
    /// would otherwise suppress Swift's synthesised memberwise init,
    /// breaking every existing call site (tests, SettingsViewModel
    /// snapshots, etc.). Declaring it explicitly preserves the
    /// `(theme:language:pushEnabled:)` signature with default
    /// arguments matching the property declarations.
    init(theme: ThemeMode = .system,
         language: String = "en",
         pushEnabled: Bool = true) {
        self.theme = theme
        self.language = language
        self.pushEnabled = pushEnabled
    }

    /// Custom decoder that gracefully tolerates an unknown `theme`
    /// raw value. Without this, a future app version that adds e.g.
    /// `case oled` and persists `AppSettings` to JSON (iCloud sync,
    /// backup/restore, remote config) would make the JSON unreadable
    /// for older app versions — `JSONDecoder` would throw
    /// `typeMismatch` and the user would lose ALL settings (theme +
    /// language + push) just because one field had an unknown case.
    ///
    /// Falling back to `.system` (the documented default) preserves
    /// the rest of the snapshot and matches the behaviour of
    /// `SettingsViewModel.loadSettings()`, which already does
    /// `ThemeMode(rawValue: storedTheme ?? "") ?? .system` at the
    /// UserDefaults level.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `decodeIfPresent` returns `nil` for both missing keys and
        // explicit `null`; we then try `ThemeMode(rawValue:)` and
        // fall back to `.system` for unknown raw values.
        if let raw = try container.decodeIfPresent(String.self, forKey: .theme),
           let mode = ThemeMode(rawValue: raw) {
            theme = mode
        } else {
            theme = .system
        }
        // Language defaults to "en" if absent or null — matches the
        // property's default value and the catalog's fallback.
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        if language.isEmpty { language = "en" }
        // `Bool` decoding is strict; absence / null falls back to
        // the property's default (`true`).
        pushEnabled = try container.decodeIfPresent(Bool.self, forKey: .pushEnabled) ?? true
    }
}
