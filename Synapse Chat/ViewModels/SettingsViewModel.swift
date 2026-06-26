//
//  SettingsViewModel.swift
//  Synapse Chat
//
//  ObservableObject for app-level settings:
//  - Theme (system / light / dark)
//  - Language (one of 20 supported)
//  - Push notifications toggle
//  - Current user info
//
//  Persists to UserDefaults. Logout delegates to AuthManager via
//  the injected api so this VM stays focused on settings.
//

import Foundation
import Combine
import SwiftUI

@MainActor
final class SettingsViewModel: ObservableObject {

    // MARK: - Published state

    @Published var theme: ThemeMode {
        didSet { schedulePersist() }
    }
    @Published var language: String {
        didSet { schedulePersist() }
    }
    @Published var pushEnabled: Bool {
        didSet { schedulePersist() }
    }
    @Published var userInfo: UserInfo?

    // MARK: - Private

    private let api = SynapseAPI.shared
    private var persistTask: Task<Void, Never>?

    /// UserDefaults keys.
    private enum Key {
        static let theme = "synapse.settings.theme"
        static let language = "synapse.settings.language"
        static let push = "synapse.settings.pushEnabled"
        static let userInfo = "synapse.settings.userInfo"
    }

    // MARK: - Init

    init() {
        // Seed defaults before reading so @Published didSet doesn't fire writes on init.
        let storedTheme = UserDefaults.standard.string(forKey: Key.theme)
        let storedLang = UserDefaults.standard.string(forKey: Key.language)
        let storedPush = UserDefaults.standard.object(forKey: Key.push) as? Bool

        self.theme = ThemeMode(rawValue: storedTheme ?? "") ?? .system
        self.language = storedLang ?? Self.defaultLanguage()
        // Default to `true` to match `AppSettings.default.pushEnabled`.
        // Previously this defaulted to `false`, which meant a first-launch
        // user had push silently disabled even though the AppSettings
        // model claimed it should be on. The actual permission prompt
        // is gated by `PushManager.requestPermission()` in the App entry
        // point, so defaulting to `true` here only controls whether we
        // *ask* the system for permission on first authenticated launch.
        self.pushEnabled = storedPush ?? true
        self.userInfo = Self.loadUserInfo()

        // DidSet will not fire during init, so we are safe.
    }

    // MARK: - Load / Save

    /// Reloads all settings from UserDefaults (overrides in-memory state).
    func loadSettings() {
        let storedTheme = UserDefaults.standard.string(forKey: Key.theme)
        let storedLang = UserDefaults.standard.string(forKey: Key.language)
        let storedPush = UserDefaults.standard.object(forKey: Key.push) as? Bool

        if let raw = storedTheme, let mode = ThemeMode(rawValue: raw) {
            theme = mode
        } else {
            theme = .system
        }
        language = storedLang ?? Self.defaultLanguage()
        pushEnabled = storedPush ?? true
        userInfo = Self.loadUserInfo()
    }

    /// Persists current settings to UserDefaults. Debounced so rapid
    /// toggles don't cause a write storm.
    func saveSettings() {
        UserDefaults.standard.set(theme.rawValue, forKey: Key.theme)
        UserDefaults.standard.set(language, forKey: Key.language)
        UserDefaults.standard.set(pushEnabled, forKey: Key.push)
        if let userInfo = userInfo {
            if let data = try? JSONEncoder().encode(userInfo) {
                UserDefaults.standard.set(data, forKey: Key.userInfo)
            }
        } else {
            UserDefaults.standard.removeObject(forKey: Key.userInfo)
        }
    }

    /// Persists the user info (called after login).
    func storeUserInfo(_ info: UserInfo) {
        self.userInfo = info
        saveSettings()
    }

    /// Clears stored user info (called after logout).
    func clearUserInfo() {
        self.userInfo = nil
        UserDefaults.standard.removeObject(forKey: Key.userInfo)
    }

    // MARK: - Logout

    /// Logs the user out via the API and clears local user info.
    func logout() async {
        do {
            try await api.logout()
        } catch {
            // Even if the network call fails, clear local state so the
            // user is returned to the login screen.
            #if DEBUG
            print("[SettingsViewModel] logout error: \(error)")
            #endif
        }
        clearUserInfo()
    }

    // MARK: - Helpers

    /// Coalesces rapid mutations into a single UserDefaults write.
    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            try? await Task.sleep(nanoseconds: 250_000_000) // 0.25s
            if Task.isCancelled { return }
            self.saveSettings()
        }
    }

    /// Picks a sensible default language from the device locale.
    private static func defaultLanguage() -> String {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let code = String(preferredLang.prefix(2))
        return LanguageCatalog.codes.contains(code) ? code : "en"
    }

    /// Loads stored UserInfo from UserDefaults.
    private static func loadUserInfo() -> UserInfo? {
        guard let data = UserDefaults.standard.data(forKey: Key.userInfo) else {
            return nil
        }
        return try? JSONDecoder().decode(UserInfo.self, from: data)
    }
}
