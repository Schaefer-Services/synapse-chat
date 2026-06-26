//
//  AuthManager.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Centralised authentication state for the app.
//
//  - Owns a single `SynapseAPI` instance for issuing auth requests.
//  - Persists the JWT in the Keychain via `KeychainHelper`.
//  - Persists the cached `UserInfo` in UserDefaults so the UI can
//    display the user's name/email immediately on cold launch,
//    before the network validation round-trip completes.
//  - All public methods are async and never throw — failures are
//    surfaced via the `error` published property so the UI can
//    bind directly to it without do/catch.
//
//  Concurrency
//  -----------
//  `AuthManager` is `@MainActor`-isolated because it owns published
//  UI state. The `init` is MainActor-isolated too — callers
//  (the App's `@StateObject` and `@MainActor`-annotated tests)
//  are already on MainActor. The cached-user-info loader is
//  `nonisolated` so `init` can call it without an isolation hop;
//  this is safe because `UserDefaults` and `JSONDecoder` are
//  thread-safe.
//

import Foundation
import Combine

@MainActor
class AuthManager: ObservableObject {

    /// Shared singleton for the app's root view. Prefer injecting an
    /// explicit instance in tests/previews.
    ///
    /// MainActor-isolated because construction touches MainActor state.
    /// Callers that aren't already on MainActor must `await` it.
    static let shared = AuthManager()

    // MARK: - Published state

    @Published var isAuthenticated: Bool = false
    @Published var currentUser: UserInfo?
    @Published var isLoading: Bool = false
    @Published var error: String?

    // MARK: - Dependencies

    let api: SynapseAPI
    private let keychain: KeychainHelper
    private let defaults: UserDefaults

    /// UserDefaults key for the cached `UserInfo` JSON blob.
    ///
    /// `nonisolated` because it's an immutable string constant —
    /// safe to reference from any isolation domain.
    nonisolated private static let userInfoKey = "synapse.auth.userInfo"

    // MARK: - Init

    init(
        api: SynapseAPI = SynapseAPI(),
        keychain: KeychainHelper = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.api = api
        self.keychain = keychain
        self.defaults = defaults
        // Eagerly load any cached profile so the UI has something to
        // show before `restoreSession()` finishes its network call.
        self.currentUser = Self.loadCachedUserInfo(from: defaults)
    }

    // MARK: - Login

    /// Attempts to log the user in with email + password.
    /// On success, persists the token and the returned user info.
    func login(email: String, password: String) async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            let user = try await api.login(email: email, password: password)
            currentUser = user
            persistUserInfo(user)
            isAuthenticated = true
        } catch let apiError as SynapseAPIError {
            error = apiError.errorDescription
            isAuthenticated = false
            // Make sure no stale token lingers from a previous session.
            keychain.delete()
        } catch {
            self.error = error.localizedDescription
            isAuthenticated = false
            keychain.delete()
        }
    }

    // MARK: - Registration (Zyklus A, Bug A2.1)

    /// Attempts to register a new account with email + password + optional
    /// display name. On success, the server returns a JWT which is stored
    /// in the Keychain, and `isAuthenticated` flips to `true` so the user
    /// is logged in immediately without a separate login step.
    ///
    /// On failure, `error` is set with a user-facing message and
    /// `isAuthenticated` stays `false`. The server returns 409 when the
    /// email is already registered; this is mapped to a clear message.
    func register(email: String, password: String, displayName: String? = nil) async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            let user = try await api.register(email: email, password: password, displayName: displayName)
            currentUser = user
            persistUserInfo(user)
            isAuthenticated = true
        } catch let apiError as SynapseAPIError {
            error = apiError.errorDescription
            isAuthenticated = false
            keychain.delete()
        } catch {
            self.error = error.localizedDescription
            isAuthenticated = false
            keychain.delete()
        }
    }

    // MARK: - Logout

    /// Logs the user out. Always clears local state, even if the server
    /// call fails (e.g. offline) — otherwise the user could get stuck
    /// in a "logged in but broken" state.
    func logout() async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            try await api.logout()
        } catch {
            // We're logging out anyway — surface the error for visibility
            // but still clear local state below.
            #if DEBUG
            print("[AuthManager] logout network error: \(error.localizedDescription)")
            #endif
        }
        clearLocalState()
    }

    // MARK: - Session restore

    /// Called at app launch to silently restore a previously stored session.
    /// If a token exists, validates it against the server and flips
    /// `isAuthenticated` accordingly. Fails silently — never throws.
    func restoreSession() async {
        guard keychain.hasToken else {
            // No token = definitely not authenticated.
            isAuthenticated = false
            return
        }
        isLoading = true
        defer { isLoading = false }

        let valid = await validateToken()
        if valid {
            isAuthenticated = true
            // If we don't yet have a cached user profile (e.g. first
            // launch after upgrade), there's nothing we can recover
            // without another network round-trip — leave it nil and
            // let the UI show a generic placeholder.
        } else {
            // Token is invalid/expired — clear everything so the user
            // sees the login screen.
            clearLocalState()
        }
    }

    /// Probes the server with the current token. Returns false (rather
    /// than throwing) when the token is missing or rejected.
    func validateToken() async -> Bool {
        do {
            return try await api.validateToken()
        } catch {
            #if DEBUG
            print("[AuthManager] validateToken error: \(error.localizedDescription)")
            #endif
            return false
        }
    }

    // MARK: - Private helpers

    private func persistUserInfo(_ user: UserInfo) {
        if let data = try? JSONEncoder().encode(user) {
            defaults.set(data, forKey: Self.userInfoKey)
        }
    }

    private func clearLocalState() {
        keychain.delete()
        defaults.removeObject(forKey: Self.userInfoKey)
        currentUser = nil
        isAuthenticated = false
        error = nil
    }

    /// Loads the cached `UserInfo` from UserDefaults.
    ///
    /// `nonisolated` because it touches only thread-safe APIs
    /// (`UserDefaults`, `JSONDecoder`). `UserInfo` is `Sendable`,
    /// so its `Decodable` conformance is nonisolated too.
    nonisolated private static func loadCachedUserInfo(from defaults: UserDefaults) -> UserInfo? {
        guard let data = defaults.data(forKey: userInfoKey) else {
            return nil
        }
        return try? JSONDecoder().decode(UserInfo.self, from: data)
    }
}
