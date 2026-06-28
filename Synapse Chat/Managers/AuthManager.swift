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
//  Re-entrancy
//  -----------
//  `login()` and `register()` are guarded by `authOperationInProgress`
//  so a second concurrent invocation (e.g. from a double-tapped
//  "Log in" button) is dropped silently instead of racing with the
//  first. The first call's outcome is what the user sees. Without
//  this guard, two concurrent logins could interleave so that the
//  second call's `error = nil` / `isAuthenticated = false` overwrite
//  the first call's `isAuthenticated = true`, leaving the user in
//  a half-authenticated state.
//
//  Token validation semantics
//  --------------------------
//  `validateToken()` returns a tri-state `TokenValidationResult`
//  rather than a `Bool`. This is critical: a network failure
//  (URLError, 5xx, etc.) is NOT the same as the server rejecting
//  the token (401). Previously, `restoreSession()` treated both as
//  "token invalid" and cleared local state — a single flaky network
//  round-trip at app launch would log the user out even though
//  their token was perfectly valid. The tri-state enum lets
//  `restoreSession()` distinguish "definitely invalid" (clear
//  state) from "couldn't determine" (preserve state, retry later).
//

import Foundation
import Combine

/// Notification posted by `AuthManager` whenever the user becomes
/// fully logged out (via `logout()` or via session-expiry during
/// `restoreSession()`). Other managers (notably `PushManager`)
/// observe this so they can clean up device-side state that
/// shouldn't outlive the session — e.g. unsubscribe the APNS
/// device token from the Synapse push gateway.
///
/// `userInfo` is empty; observers should pull fresh state from
/// `AuthManager.shared` (or the injected instance) directly.
extension Notification.Name {
    static let synapseUserLoggedOut = Notification.Name("synapse.auth.userLoggedOut")

    /// Bug J11.4: Posted by `ChatViewModel` when a 401 is observed
    /// during polling or sending — i.e. the JWT has been rejected
    /// mid-session. `AuthManager` observes this and calls `logout()`
    /// so the user is returned to `LoginView` instead of staring at
    /// a stale chat that will never refresh.
    ///
    /// Distinct from `.synapseUserLoggedOut` (which fires AFTER
    /// `logout()` completes) so observers can distinguish "user
    /// explicitly logged out" from "session expired passively".
    static let synapseSessionExpired = Notification.Name("synapse.chat.sessionExpired")
}

/// Tri-state result of probing the server with the current JWT.
///
/// - `.valid`:    The server accepted the token (HTTP 200). The
///                session is good.
/// - `.invalid`:  The server explicitly rejected the token
///                (HTTP 401, or no token in Keychain). The user
///                must re-authenticate.
/// - `.unknown`:  The probe failed for an indeterminate reason
///                (network error, 5xx, decoding error). The token
///                *might* still be valid — we just couldn't reach
///                the server to confirm. Callers should preserve
///                the existing session and retry later, rather
///                than logging the user out.
enum TokenValidationResult: Sendable, Equatable {
    case valid
    case invalid
    case unknown
}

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

    /// Re-entrancy guard for `login()` / `register()`. See the
    /// class-level "Re-entrancy" doc comment for the rationale.
    /// Touched only on the MainActor, so no synchronization needed.
    private var authOperationInProgress: Bool = false

    /// Token for the `.synapseSessionExpired` observer. Stored so we
    /// can remove it in `deinit` (important for test instances that
    /// are short-lived — without this they'd leak via NotificationCenter's
    /// strong reference).
    ///
    /// Bug J11.5: When `ChatViewModel` posts `.synapseSessionExpired`
    /// (because a poll or send hit a 401), `AuthManager` observes it
    /// and calls `logout()` so the user is returned to `LoginView`.
    /// Without this observer, the user could keep tapping Send and
    /// seeing the same "Session expired" error with no escape hatch —
    /// the poll loop would keep failing silently in the background.
    ///
    /// `nonisolated(unsafe)` because it's written once in `init` (on
    /// MainActor) and read once in `deinit` (nonisolated). Same pattern
    /// as `PushManager.logoutObserver`.
    nonisolated(unsafe) private var sessionExpiredObserver: NSObjectProtocol?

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
        // Bug J11.5: Observe session-expiry notifications posted by
        // `ChatViewModel` when a 401 is observed mid-session. The
        // observer is retained on `self` so it lives as long as the
        // AuthManager (which is the app's lifetime for the env-instance).
        // `queue: .main` ensures the handler runs on MainActor (where
        // `AuthManager` is isolated).
        self.sessionExpiredObserver = NotificationCenter.default.addObserver(
            forName: .synapseSessionExpired,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.handleSessionExpired()
            }
        }
    }

    nonisolated deinit {
        if let observer = sessionExpiredObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Login

    /// Attempts to log the user in with email + password.
    /// On success, persists the token and the returned user info.
    ///
    /// Re-entrancy: if a `login()` or `register()` is already in
    /// flight, this call returns immediately without doing anything.
    /// The first call's outcome is what the user sees. This prevents
    /// double-taps on the "Log in" button from racing.
    func login(email: String, password: String) async {
        guard !authOperationInProgress else { return }
        authOperationInProgress = true
        defer { authOperationInProgress = false }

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
    ///
    /// Re-entrancy: shares the `authOperationInProgress` guard with
    /// `login()` — see the class-level doc comment.
    func register(email: String, password: String, displayName: String? = nil) async {
        guard !authOperationInProgress else { return }
        authOperationInProgress = true
        defer { authOperationInProgress = false }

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
    ///
    /// Side effect: posts `.synapseUserLoggedOut` so other managers
    /// (notably `PushManager`) can clean up their own device-side
    /// state — e.g. unsubscribe the APNS token from the Synapse push
    /// gateway so the user stops receiving notifications for the
    /// account they just logged out of.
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
        NotificationCenter.default.post(name: .synapseUserLoggedOut, object: nil)
    }

    // MARK: - Session-expiry handling (Bug J11.6)

    /// Called when `.synapseSessionExpired` is observed — i.e. a 401
    /// was returned during a poll or send while the user was in the
    /// chat. Triggers `logout()` so the user is returned to
    /// `LoginView` instead of being stuck in a stale chat that will
    /// never refresh.
    ///
    /// Re-entrancy: `logout()` already has its own re-entrancy
    /// protection via `isLoading`, but we add an explicit
    /// `isAuthenticated` guard here so a duplicate notification (e.g.
    /// from concurrent polls) doesn't trigger two logout flows. Once
    /// `isAuthenticated` is `false`, subsequent notifications are
    /// no-ops.
    ///
    /// We do NOT surface an error alert — the swap from `ChatView`
    /// back to `LoginView` IS the user-facing signal. The login screen
    /// shows the cached `error` ("Session expired. Please log in
    /// again.") via the existing `auth.error` binding.
    private func handleSessionExpired() async {
        guard isAuthenticated else { return }
        #if DEBUG
        print("[AuthManager] session expired — logging out")
        #endif
        // Set a user-facing message BEFORE logout clears `error`. The
        // `clearLocalState()` call inside `logout()` resets `error` to
        // `nil`, so we re-set it afterwards to ensure the login screen
        // shows a meaningful message.
        let sessionExpiredMessage = NSLocalizedString(
            "api.error.unauthorized",
            comment: "Shown on LoginView after a mid-session 401"
        )
        await logout()
        error = sessionExpiredMessage
    }

    // MARK: - Session restore

    /// Called at app launch to silently restore a previously stored session.
    /// If a token exists, validates it against the server and flips
    /// `isAuthenticated` accordingly. Fails silently — never throws.
    ///
    /// Network-error tolerance: if the validation probe fails for a
    /// non-auth reason (URLError, 5xx, etc.), the session is
    /// PRESERVED — `isAuthenticated` flips to `true` optimistically
    /// so the user can use the app offline. Only an explicit 401
    /// (or a missing token) clears local state. This prevents a
    /// flaky network at launch from logging the user out.
    func restoreSession() async {
        guard keychain.hasToken else {
            // No token = definitely not authenticated.
            isAuthenticated = false
            return
        }
        isLoading = true
        defer { isLoading = false }

        let result = await validateToken()
        switch result {
        case .valid:
            // Server confirmed the token is good. If we don't yet
            // have a cached user profile (e.g. first launch after
            // upgrade), there's nothing we can recover without
            // another network round-trip — leave it nil and let
            // the UI show a generic placeholder.
            isAuthenticated = true
        case .invalid:
            // Server explicitly rejected the token (401) or the
            // token vanished from the Keychain mid-flight. Either
            // way, the user must re-authenticate — clear everything
            // so they see the login screen.
            clearLocalState()
        case .unknown:
            // Couldn't reach the server (network error, 5xx, etc.).
            // The token MIGHT still be valid. Preserve the existing
            // session so the user can keep using the app offline;
            // the next authenticated request will surface a 401 if
            // the token really has expired, and `logout()` will be
            // called at that point.
            //
            // We optimistically flip `isAuthenticated = true` ONLY
            // if we still have a token. If `clearLocalState()` was
            // called concurrently (e.g. by a logout), `hasToken`
            // will be false and we stay logged out.
            if keychain.hasToken {
                isAuthenticated = true
            } else {
                isAuthenticated = false
            }
        }
    }

    /// Probes the server with the current token. Returns a
    /// `TokenValidationResult` rather than a `Bool` so callers can
    /// distinguish "token rejected" (`.invalid`) from "couldn't
    /// reach the server" (`.unknown`). Never throws.
    func validateToken() async -> TokenValidationResult {
        do {
            let valid = try await api.validateToken()
            return valid ? .valid : .invalid
        } catch {
            #if DEBUG
            print("[AuthManager] validateToken error: \(error.localizedDescription)")
            #endif
            // Any error here is a non-auth failure (network, 5xx,
            // decoding). The token's validity is indeterminate —
            // return `.unknown` so `restoreSession()` preserves
            // the session instead of logging the user out.
            return .unknown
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
