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
//  Review fixes (round 2):
//    VM.1 The debounced `schedulePersist()` used `Task.sleep`, which
//         iOS suspends the moment the app moves to the background.
//         If the user changed a setting and then immediately
//         backgrounded the app (or the system killed it within the
//         0.25 s debounce window), the change was lost — the next
//         launch read the pre-change value from UserDefaults. Added
//         a `flushPersist()` method that cancels the pending task
//         and writes synchronously, wired to
//         `UIApplication.willResignActiveNotification` so the
//         debounced write is flushed the instant the app leaves the
//         foreground.
//

import Foundation
import Combine
import SwiftUI
#if os(iOS) || os(tvOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
final class SettingsViewModel: ObservableObject {

    // MARK: - Published state

    @Published var theme: ThemeMode {
        didSet { schedulePersist() }
    }
    @Published var language: String {
        didSet {
            schedulePersist()
            // Apply the language at runtime via the LanguageManager
            // swizzle. Without this, the picker persisted the user's
            // choice but the app's UI never actually changed language
            // — `NSLocalizedString` and `LocalizedStringKey` only
            // consult `Bundle.main`'s preferred localisation, which
            // is determined by the device locale, not `UserDefaults`.
            //
            // `LanguageManager` is `@MainActor`-isolated, and so is
            // this ViewModel, so we can call it directly from
            // `didSet` without an actor hop.
            LanguageManager.shared.setLanguage(language)
        }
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

        // DidSet will not fire during init, so we are safe — but the
        // LanguageManager swizzle also needs to be initialised with
        // the persisted language so that NSLocalizedString returns the
        // correct language on the very first render after launch.
        // Without this, the user would see the system language for
        // one frame and then a jarring switch to their chosen language
        // on the first SettingsViewModel mutation.
        LanguageManager.shared.setLanguage(self.language)

        // VM.1: Flush any pending debounced write when the app leaves
        // the foreground. `Task.sleep` is suspended by iOS the moment
        // the app backgrounds, so without this observer a setting
        // changed within the 0.25 s debounce window would be lost if
        // the app was then killed.
        Self.registerBackgroundFlushObserver(self)
    }

    deinit {
        // Defensive: cancel any pending debounced write so the
        // `Task` doesn't try to fire its closure on a deallocated
        // view model. The `[weak self]` capture already prevents a
        // strong reference cycle, but cancelling explicitly is
        // clearer and avoids the one-tick race where the closure
        // runs before the weak self check.
        persistTask?.cancel()
        Self.removeBackgroundFlushObserver(self)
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

    // MARK: - Mind Key (Bug B.5 — Power-User feature)

    /// Persists the Mind Key to the Keychain via `SynapseAPI`'s
    /// `mindKeychain`. Pass an empty string to clear the key (also
    /// used by `SettingsView`'s "Clear Mind Key" button).
    ///
    /// Routed through the ViewModel rather than accessed directly from
    /// the View so the View never touches the service layer — per the
    /// MVVM contract documented in `documentation/architecture.md`.
    /// The underlying `SynapseAPI.setMindKey(_:)` call is synchronous
    /// and thread-safe (Keychain Services), so no actor hop is needed.
    func setMindKey(_ key: String) {
        api.setMindKey(key)
    }

    /// Whether a Mind Key is currently stored in the Keychain.
    /// Read by `SettingsView.onAppear` so the Mind-Key section can
    /// render the appropriate state (configured vs. input field).
    var hasMindKey: Bool {
        api.hasMindKey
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

    /// VM.1: Flushes any pending debounced write immediately.
    ///
    /// Called from `UIApplication.willResignActiveNotification` so
    /// that a setting changed within the 0.25 s debounce window is
    /// not lost when the app moves to the background (where
    /// `Task.sleep` is suspended by iOS). Safe to call at any time
    /// — `persistTask?.cancel()` is a no-op when there's no pending
    /// task, and `saveSettings()` only touches `UserDefaults`
    /// (which Apple documents as thread-safe).
    ///
    /// MainActor-isolated like the rest of the class. The
    /// `willResignActive` observer is registered with
    /// `queue: .main`, so its callback runs on the main thread and
    /// can call this method directly.
    func flushPersist() {
        persistTask?.cancel()
        persistTask = nil
        saveSettings()
    }

    // MARK: - Background flush observer (VM.1)

    /// Weak storage so the observer doesn't keep the view model
    /// alive. Maps the observable `SettingsViewModel` instance to
    /// its registered observer token, so `deinit` can remove the
    /// observer cleanly.
    nonisolated(unsafe) private static var observers: [ObjectIdentifier: NSObjectProtocol] = [:]
    private static let observersLock = NSLock()

    /// Registers a `willResignActive` observer that calls
    /// `flushPersist()` on the given view model. Idempotent —
    /// calling twice with the same instance registers only one
    /// observer.
    nonisolated private static func registerBackgroundFlushObserver(_ vm: SettingsViewModel) {
        let key = ObjectIdentifier(vm)
        observersLock.lock()
        defer { observersLock.unlock() }
        guard observers[key] == nil else { return }
        // `queue: .main` ensures the callback runs on the main
        // thread, so it can safely call `flushPersist()` (which is
        // MainActor-isolated along with the rest of the class).
        let observer = NotificationCenter.default.addObserver(
            forName: Self.willResignActiveName,
            object: nil,
            queue: .main
        ) { [weak vm] _ in
            // Dispatch to a MainActor Task so the call is properly
            // isolated even under Swift 6 strict concurrency
            // (which the project may opt into later). In Swift 5
            // mode this is equivalent to a direct call because the
            // notification already fires on `.main`.
            Task { @MainActor [weak vm] in
                vm?.flushPersist()
            }
        }
        observers[key] = observer
    }

    /// Removes the observer registered via
    /// `registerBackgroundFlushObserver(_:)`. Safe to call from
    /// `deinit` — `nil` is treated as a no-op.
    nonisolated private static func removeBackgroundFlushObserver(_ vm: SettingsViewModel) {
        let key = ObjectIdentifier(vm)
        observersLock.lock()
        defer { observersLock.unlock() }
        if let observer = observers.removeValue(forKey: key) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Cross-platform notification name for "app is about to leave
    /// the foreground". On iOS/tvOS this is
    /// `UIApplication.willResignActiveNotification`; on macOS
    /// `NSApplication.willResignActiveNotification` serves the same
    /// role (fired when the app loses active status, e.g. another
    /// app comes to the foreground).
    nonisolated private static var willResignActiveName: Notification.Name {
        #if os(iOS) || os(tvOS)
        return UIApplication.willResignActiveNotification
        #elseif os(macOS)
        return NSApplication.willResignActiveNotification
        #else
        return Notification.Name("synapse.noop")
        #endif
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
