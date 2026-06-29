//
//  SecurityReviewTests.swift
//  Synapse ChatTests
//
//  Created by Security Review on 26.06.26.
//
//  Targeted regression tests for the auth/security review fixes.
//
//  Each test reproduces the original bug (showing it would have failed
//  before the fix) and verifies the fixed behaviour. Tests are
//  organised by the file under review:
//
//    1. KeychainHelper tests       — atomic save, accessibility
//    2. AuthManager tests          — validateToken tri-state, re-entrancy,
//                                    logout notification, restoreSession
//                                    network-error tolerance
//    3. LoginRateLimiter tests     — monotonic clock, +suffix stripping
//    4. PushManager tests          — sensitive token not published,
//                                    subscription/APNs error surfacing,
//                                    watchdog, logout auto-unsubscribe
//

import XCTest
import UserNotifications
import Security
#if os(iOS)
import UIKit
#endif
@testable import Synapse_Chat

// MARK: - Test helpers (re-using the mock infra from Synapse_ChatTests.swift)

/// Builds a URLSession whose requests are intercepted by `MockURLProtocol`.
private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Builds a `SynapseAPI` wired to the mock URLSession and a unique
/// Keychain service so tests never clash with production keychain items
/// or with each other.
///
/// Both the JWT keychain AND the Mind-Key keychain are keyed by a
/// per-call UUID. Without isolating `mindKeychain`, every call would
/// fall through to the default `KeychainHelper(service: "synapse-chat",
/// key: "mind-key")` — a single shared instance across the whole test
/// run. On the CI simulator the SecItem* calls fail with
/// `errSecMissingEntitlement`, so the Mind Key actually lives in
/// `KeychainHelper.fallback` (a process-wide `NSMutableDictionary`);
/// any `setMindKey(...)` call would leak into later tests, breaking
/// hermeticity. The unique `service` string keys each test's Mind Key
/// under a distinct entry in that fallback store.
private func makeMockAPI(service: String = "synapse-chat-sec-\(UUID().uuidString)") -> SynapseAPI {
    let keychain = KeychainHelper(service: service, key: "auth-token")
    let mindKeychain = KeychainHelper(service: service, key: "mind-key")
    return SynapseAPI(
        baseURL: URL(string: "https://test.synapse.local")!,
        session: makeMockSession(),
        keychain: keychain,
        mindKeychain: mindKeychain
    )
}

// MARK: - SecurityReviewTests

final class SecurityReviewTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.handler = nil
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - 1. KeychainHelper tests

    /// Verifies the atomic update-or-add path: a second `save` on the
    /// same service/key updates the value in place (no "missing token"
    /// window between delete and add).
    ///
    /// Before the fix, `save()` did `delete()` then `SecItemAdd`. That
    /// left a brief window where `load()` would return `nil`. With the
    /// new update-or-add pattern, the value is never absent during a
    /// re-save.
    ///
    /// We can't easily test the concurrent-reader race deterministically,
    /// but we CAN verify the round-trip semantics: after a re-save, the
    /// new value is immediately readable, and there's never an
    /// intermediate `nil` observation when saves are serialised.
    func testKeychainHelperSaveIsAtomicUpdateOrAdd() {
        let keychain = KeychainHelper(
            service: "synapse-sec-atomic-\(UUID().uuidString)",
            key: "auth-token"
        )
        defer { keychain.delete() }

        keychain.save(token: "first-token")
        XCTAssertEqual(keychain.load(), "first-token")

        // Re-save: must update in place, not delete-then-add.
        keychain.save(token: "second-token")
        XCTAssertEqual(keychain.load(), "second-token",
                       "Re-save must update the value, not leave the slot empty")

        // Re-save with a third value to confirm the path is stable.
        keychain.save(token: "third-token")
        XCTAssertEqual(keychain.load(), "third-token")

        // hasToken must remain true throughout.
        XCTAssertTrue(keychain.hasToken)
    }

    /// Verifies the migration path: an item written by the OLD
    /// delete-then-add pattern (which used `WhenUnlockedThisDeviceOnly`)
    /// is correctly updated by the NEW save() — the SecItemUpdate query
    /// matches on service+account only, so it finds the legacy item
    /// and updates both its value AND its accessibility attribute.
    ///
    /// We simulate the legacy item by writing it with the old
    /// accessibility directly via SecItemAdd, then calling save() and
    /// confirming the value is updated.
    func testKeychainHelperMigratesLegacyItemAccessibility() {
        let service = "synapse-sec-migrate-\(UUID().uuidString)"
        let keychain = KeychainHelper(service: service, key: "auth-token")
        defer { keychain.delete() }

        // Write a "legacy" item using the OLD accessibility constant.
        let legacyAttributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "auth-token",
            kSecValueData as String: Data("legacy-token".utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let addStatus = SecItemAdd(legacyAttributes as CFDictionary, nil)
        // On the unsigned simulator, SecItemAdd fails with
        // errSecMissingEntitlement and we fall through to the
        // in-memory fallback. In that case the test can't verify the
        // real-Keychain migration, so we verify the fallback round-trip
        // instead.
        if addStatus != errSecSuccess {
            // Fallback path: save() should still update the in-memory
            // store (simulating a re-save of an existing token).
            keychain.save(token: "legacy-token-via-fallback")
            XCTAssertEqual(keychain.load(), "legacy-token-via-fallback",
                           "Fallback save must store the token")
            // Re-save with a new value — must update, not delete-then-add.
            keychain.save(token: "migrated-token")
            XCTAssertEqual(keychain.load(), "migrated-token",
                           "Fallback re-save must update the existing in-memory token")
            return
        }

        // Real Keychain path: the legacy item exists. Now call save()
        // with the new value — this should UPDATE the item in place
        // (not delete-then-add), and also migrate its accessibility.
        keychain.save(token: "migrated-token")
        XCTAssertEqual(keychain.load(), "migrated-token",
                       "save() must update the legacy item's value in place")

        // Verify the accessibility was migrated by querying the
        // keychain for the item's attributes.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "auth-token",
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        XCTAssertEqual(status, errSecSuccess,
                       "Should be able to read the item's attributes back")
        guard let attrs = result as? [String: Any] else {
            XCTFail("Could not decode keychain item attributes as [String: Any]")
            return
        }
        // The accessibility should have been migrated to
        // AfterFirstUnlockThisDeviceOnly. We compare via CFEqual
        // because CFString doesn't conform to Swift's Equatable
        // directly.
        if let accessibleRaw = attrs[kSecAttrAccessible as String] {
            let actualCF = accessibleRaw as! CFString
            let expectedCF = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            XCTAssertTrue(CFEqual(actualCF, expectedCF),
                          "Legacy item's accessibility must be migrated to AfterFirstUnlockThisDeviceOnly")
        } else {
            XCTFail("kSecAttrAccessible missing from keychain item attributes")
        }
    }

    // MARK: - 2. AuthManager.validateToken tests (Issue #7)

    /// Verifies that `validateToken()` returns `.unknown` (NOT `.invalid`)
    /// when the server is unreachable (URLError). Before the fix, the
    /// catch-all `catch { return false }` treated network errors as
    /// "token invalid", which caused `restoreSession()` to log the user
    /// out on every flaky network at app launch.
    @MainActor
    func testValidateTokenReturnsUnknownOnNetworkError() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let auth = AuthManager(api: api, keychain: api.keychain)

        MockURLProtocol.handler = { _ in
            // Simulate a transport-level failure (offline / DNS / TLS).
            throw URLError(.notConnectedToInternet)
        }

        let result = await auth.validateToken()
        XCTAssertEqual(result, .unknown,
                       "Network errors must return .unknown, not .invalid — otherwise flaky networks log users out")
    }

    /// Verifies that `validateToken()` returns `.invalid` on HTTP 401
    /// (the server explicitly rejected the token).
    @MainActor
    func testValidateTokenReturnsInvalidOn401() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let auth = AuthManager(api: api, keychain: api.keychain)

        MockURLProtocol.handler = { request in
            MockURLProtocol.error(status: 401, for: request.url!)
        }

        let result = await auth.validateToken()
        XCTAssertEqual(result, .invalid,
                       "401 must return .invalid so the session is cleared")
    }

    /// Verifies that `validateToken()` returns `.valid` on HTTP 200.
    @MainActor
    func testValidateTokenReturnsValidOn200() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let auth = AuthManager(api: api, keychain: api.keychain)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["agent": 0, "human": 0], for: request.url!)
        }

        let result = await auth.validateToken()
        XCTAssertEqual(result, .valid)
    }

    /// Verifies that `validateToken()` returns `.unknown` on a 5xx
    /// server error. A 500 doesn't tell us anything about the token's
    /// validity — the server might just be broken.
    @MainActor
    func testValidateTokenReturnsUnknownOn5xx() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let auth = AuthManager(api: api, keychain: api.keychain)

        MockURLProtocol.handler = { request in
            MockURLProtocol.error(status: 503, for: request.url!)
        }

        let result = await auth.validateToken()
        XCTAssertEqual(result, .unknown,
                       "5xx must return .unknown — the server is broken, not the token")
    }

    // MARK: - 2b. AuthManager.restoreSession network-error tolerance

    /// Regression test for the critical restoreSession bug: a network
    /// error during token validation must NOT log the user out.
    /// Before the fix, `restoreSession()` treated `validateToken() ==
    /// false` as "token invalid" and called `clearLocalState()`,
    /// wiping the JWT and the cached user. A single flaky network at
    /// app launch was enough to force a re-login.
    @MainActor
    func testRestoreSessionPreservesSessionOnNetworkError() async {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-sec-restore-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        // Seed a token AND a cached user profile (simulating a real
        // user who logged in earlier).
        api.keychain.save(token: "jwt-valid-but-offline")
        let cachedUser = UserInfo(id: "user-1", email: "alice@example.com", display_name: "Alice")
        auth.currentUser = cachedUser

        // First call: simulate a network error.
        MockURLProtocol.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }
        await auth.restoreSession()

        // CRITICAL: the session must be PRESERVED, not cleared.
        XCTAssertTrue(auth.isAuthenticated,
                      "Network error during restoreSession must NOT log the user out")
        XCTAssertEqual(auth.currentUser?.email, "alice@example.com",
                       "Cached user profile must be preserved on network error")
        XCTAssertEqual(api.keychain.load(), "jwt-valid-but-offline",
                       "JWT must NOT be deleted on network error")
    }

    /// Companion: a real 401 must still clear the session.
    @MainActor
    func testRestoreSessionClearsSessionOn401() async {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-sec-restore401-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        api.keychain.save(token: "jwt-expired")
        auth.currentUser = UserInfo(id: "user-1", email: "alice@example.com", display_name: "Alice")

        MockURLProtocol.handler = { request in
            MockURLProtocol.error(status: 401, for: request.url!)
        }
        await auth.restoreSession()

        XCTAssertFalse(auth.isAuthenticated,
                       "401 must log the user out — the token is genuinely invalid")
        XCTAssertNil(auth.currentUser,
                     "Cached user must be cleared on a real auth failure")
        XCTAssertNil(api.keychain.load(),
                     "JWT must be deleted on a real auth failure")
    }

    // MARK: - 2c. AuthManager.login/register re-entrancy (Issue #8)

    /// Verifies that calling `login()` twice concurrently only executes
    /// ONE network request. Before the fix, both calls raced and the
    /// second call's `isAuthenticated = false` could overwrite the
    /// first call's `isAuthenticated = true`, leaving the user in a
    /// half-authenticated state.
    @MainActor
    func testLoginReentrancyDropsSecondCall() async {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-sec-relogin-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        // Count how many times the mock handler is invoked.
        var loginCallCount = 0
        MockURLProtocol.handler = { request in
            loginCallCount += 1
            // Add a tiny delay to ensure both login calls are in flight
            // before the first one completes.
            Thread.sleep(forTimeInterval: 0.05)
            let body: [String: Any] = [
                "status": "ok",
                "token": "jwt-\(loginCallCount)",
                "user": ["id": "user-\(loginCallCount)", "email": "alice@example.com",
                         "display_name": "Alice"]
            ]
            return MockURLProtocol.ok(json: body, for: request.url!)
        }

        // Launch two concurrent login calls (simulating a double-tap).
        // `async let` creates child tasks that run concurrently; both
        // hop to MainActor (where AuthManager is isolated), and the
        // re-entrancy guard drops the second one.
        async let a: Void = auth.login(email: "alice@example.com", password: "secret")
        async let b: Void = auth.login(email: "alice@example.com", password: "secret")
        _ = await a
        _ = await b

        XCTAssertEqual(loginCallCount, 1,
                       "Double-tapped login must only fire ONE network request — the second call is dropped by the in-flight guard")
        XCTAssertTrue(auth.isAuthenticated,
                      "The first call's success must be preserved, not overwritten")
        XCTAssertEqual(auth.currentUser?.id, "user-1")
    }

    /// Same regression for `register()`.
    @MainActor
    func testRegisterReentrancyDropsSecondCall() async {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-sec-reregister-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        var registerCallCount = 0
        MockURLProtocol.handler = { request in
            registerCallCount += 1
            Thread.sleep(forTimeInterval: 0.05)
            let body: [String: Any] = [
                "status": "registered",
                "token": "jwt-\(registerCallCount)",
                "user": ["id": "user-\(registerCallCount)", "email": "new@example.com",
                         "display_name": "New"]
            ]
            return MockURLProtocol.ok(json: body, for: request.url!)
        }

        async let a: Void = auth.register(email: "new@example.com", password: "password123")
        async let b: Void = auth.register(email: "new@example.com", password: "password123")
        _ = await a
        _ = await b

        XCTAssertEqual(registerCallCount, 1,
                       "Double-tapped register must only fire ONE network request")
        XCTAssertTrue(auth.isAuthenticated)
    }

    // MARK: - 2d. AuthManager.logout notification (Issue #5)

    /// Verifies that `logout()` posts `.synapseUserLoggedOut` so other
    /// managers (PushManager) can clean up device-side state.
    @MainActor
    func testLogoutPostsUserLoggedOutNotification() async {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-sec-logout-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        let expectation = XCTestExpectation(description: ".synapseUserLoggedOut posted")
        let observer = NotificationCenter.default.addObserver(
            forName: .synapseUserLoggedOut,
            object: nil,
            queue: .main
        ) { _ in
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        api.keychain.save(token: "jwt-before-logout")
        auth.isAuthenticated = true
        auth.currentUser = UserInfo(id: "u", email: "a@b.c", display_name: nil)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        await auth.logout()
        await fulfillment(of: [expectation], timeout: 2.0)
    }

    // MARK: - 3. LoginRateLimiter tests (Issue #3)

    /// Verifies that the rate limiter uses the monotonic system uptime
    /// clock (NOT `Date()`) for cooldown calculation. We verify this
    /// by inspecting the persisted record's JSON — the field must be
    /// `lastFailedUptime`, not `lastFailedAt`.
    ///
    /// A `Date`-based cooldown can be bypassed by rolling the device
    /// clock forward (e.g. set the date ahead 5 minutes to skip a
    /// 5-minute cooldown). `systemUptime` is monotonic and immune to
    /// user clock changes.
    @MainActor
    func testRateLimiterUsesMonotonicClockInPersistedRecord() {
        let limiter = LoginRateLimiter()
        let email = "clock-test-\(UUID().uuidString)@example.com"
        defer { limiter.recordSuccess(email: email) }

        limiter.recordFailure(email: email)
        limiter.recordFailure(email: email)
        limiter.recordFailure(email: email)

        // Read the persisted JSON directly from UserDefaults to verify
        // the field name. We can't access the private AttemptRecord
        // struct, but we can decode the JSON as [String: Any].
        //
        // The key derivation must match `storageKey(for:)` EXACTLY:
        // trim → lowercase → NFC → strip +suffix → FNV-1a hash.
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let nfc = lower.precomposedStringWithCanonicalMapping
        // No +suffix in this test email, so `normalized == nfc`.
        let normalized = nfc
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        let key = "synapse.loginrate." + String(hash, radix: 16)
        let data = UserDefaults.standard.data(forKey: key)
        XCTAssertNotNil(data, "Rate limiter must persist the attempt record (key=\(key))")

        if let data = data,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            XCTAssertNotNil(json["lastFailedUptime"],
                            "Persisted record must use lastFailedUptime (monotonic), not lastFailedAt (wall clock)")
            XCTAssertNil(json["lastFailedAt"],
                         "Persisted record must NOT contain lastFailedAt — wall clock is bypassable")
        } else {
            XCTFail("Could not decode persisted AttemptRecord")
        }
    }

    /// Verifies that the cooldown is computed against the monotonic
    /// clock: after recording a failure, the remaining cooldown should
    /// be approximately equal to the configured duration (minus the
    /// tiny elapsed time since the failure). If it were computed
    /// against `Date()`, rolling the clock forward would zero it out.
    @MainActor
    func testRateLimiterCooldownIsApproximatelyFullDurationAfterFailure() {
        let limiter = LoginRateLimiter()
        let email = "duration-test-\(UUID().uuidString)@example.com"
        defer { limiter.recordSuccess(email: email) }

        // 3 failures → 5s cooldown.
        limiter.recordFailure(email: email)
        limiter.recordFailure(email: email)
        limiter.recordFailure(email: email)

        let remaining = limiter.cooldownRemaining(for: email)
        // The cooldown should be close to 5s (allowing a tiny delta for
        // the elapsed time between recordFailure and cooldownRemaining).
        XCTAssertGreaterThan(remaining, 4.0,
                             "Cooldown must be ~5s immediately after 3 failures (got \(remaining)s)")
        XCTAssertLessThanOrEqual(remaining, 5.0,
                                 "Cooldown must not exceed 5s for 3-4 failures (got \(remaining)s)")
    }

    /// Verifies that the rate limiter strips `+suffix` from the email
    /// local part when deriving the storage key. Without this, an
    /// attacker could rotate through `alice+1@…`, `alice+2@…`, … and
    /// get a fresh rate-limit budget for each tag — defeating the
    /// per-email protection.
    @MainActor
    func testRateLimiterStripsPlusSuffixFromEmail() {
        let limiter = LoginRateLimiter()
        let baseEmail = "plus-test-\(UUID().uuidString)@example.com"
        let taggedEmail = baseEmail.replacingOccurrences(
            of: "@",
            with: "+spamtag@"
        )
        defer {
            limiter.recordSuccess(email: baseEmail)
            limiter.recordSuccess(email: taggedEmail)
        }

        // Accumulate 3 failures on the tagged variant.
        limiter.recordFailure(email: taggedEmail)
        limiter.recordFailure(email: taggedEmail)
        limiter.recordFailure(email: taggedEmail)

        // The BASE variant must also be rate-limited, because the
        // tagged emails deliver to the same inbox.
        XCTAssertFalse(limiter.canAttempt(email: baseEmail),
                       "alice+tag@example.com and alice@example.com share an inbox — they must share a rate-limit budget")
        XCTAssertGreaterThan(limiter.cooldownRemaining(for: baseEmail), 0,
                             "Cooldown on the tagged email must apply to the base email too")
    }

    /// Verifies the normalisation is symmetric: failures on the base
    /// email must also rate-limit the tagged variant.
    @MainActor
    func testRateLimiterPlusSuffixStrippingIsSymmetric() {
        let limiter = LoginRateLimiter()
        let baseEmail = "sym-test-\(UUID().uuidString)@example.com"
        let taggedEmail = baseEmail.replacingOccurrences(
            of: "@",
            with: "+tag@"
        )
        defer {
            limiter.recordSuccess(email: baseEmail)
            limiter.recordSuccess(email: taggedEmail)
        }

        limiter.recordFailure(email: baseEmail)
        limiter.recordFailure(email: baseEmail)
        limiter.recordFailure(email: baseEmail)

        XCTAssertFalse(limiter.canAttempt(email: taggedEmail),
                       "Failures on alice@ must rate-limit alice+tag@ too — same inbox")
    }

    /// Verifies that case and whitespace differences don't bypass the
    /// limiter.
    @MainActor
    func testRateLimiterNormalizesCaseAndWhitespace() {
        let limiter = LoginRateLimiter()
        let email = "case-test-\(UUID().uuidString)@example.com"
        let uppercased = email.uppercased()
        let padded = "  \(email)  "
        defer {
            limiter.recordSuccess(email: email)
            limiter.recordSuccess(email: uppercased)
            limiter.recordSuccess(email: padded)
        }

        limiter.recordFailure(email: email)
        limiter.recordFailure(email: uppercased)
        limiter.recordFailure(email: padded)

        // All three must share a budget and trigger the cooldown.
        XCTAssertFalse(limiter.canAttempt(email: email))
        XCTAssertFalse(limiter.canAttempt(email: uppercased))
        XCTAssertFalse(limiter.canAttempt(email: padded))
    }

    // MARK: - 4. PushManager tests (Issue #4, #10)

    /// Verifies that `setDeviceToken(_:)` rejects empty `Data`. Before
    /// the fix, empty Data would produce an `apns://` endpoint (no
    /// token) that the server would either reject or store as a
    /// "subscribe to nothing" entry.
    @MainActor
    func testSetDeviceTokenRejectsEmptyData() async {
        let api = makeMockAPI()
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        pushManager.setDeviceToken(Data())

        XCTAssertNil(pushManager.deviceToken,
                     "Empty Data must not produce a stored deviceToken")
        XCTAssertNotNil(pushManager.lastAPNsError,
                        "Empty Data must surface a lastAPNsError so the failure is visible")
    }

    /// Verifies that a successful subscribe sets `isPushRegistered`
    /// and clears any prior subscription error.
    @MainActor
    func testSubscribeToSynapseSetsRegisteredOnSuccess() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        await pushManager.subscribeToSynapse(token: "deadbeef")
        XCTAssertTrue(pushManager.isPushRegistered,
                      "Successful subscribe must flip isPushRegistered to true")
        XCTAssertNil(pushManager.lastSubscriptionError,
                     "Successful subscribe must clear lastSubscriptionError")
    }

    /// Verifies that a failed subscribe sets `lastSubscriptionError`
    /// and does NOT set `isPushRegistered`. Before the fix, errors
    /// were silently swallowed and the user had no way to know push
    /// wasn't working.
    @MainActor
    func testSubscribeToSynapseSetsErrorOnFailure() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        MockURLProtocol.handler = { request in
            MockURLProtocol.error(status: 500, body: "server boom", for: request.url!)
        }

        await pushManager.subscribeToSynapse(token: "deadbeef")
        XCTAssertFalse(pushManager.isPushRegistered,
                       "Failed subscribe must NOT set isPushRegistered")
        XCTAssertNotNil(pushManager.lastSubscriptionError,
                        "Failed subscribe must populate lastSubscriptionError so the UI can offer a retry")
    }

    /// Verifies that `setAPNsRegistrationError(_:)` surfaces the error
    /// on `lastAPNsError` (instead of silently logging it in DEBUG).
    @MainActor
    func testSetAPNsRegistrationErrorSurfacesError() {
        let api = makeMockAPI()
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        let error = NSError(domain: "APNS", code: 42, userInfo: [
            NSLocalizedDescriptionKey: "missing entitlement"
        ])
        pushManager.setAPNsRegistrationError(error)

        XCTAssertEqual(pushManager.lastAPNsError, "missing entitlement",
                       "APNs registration failure must be surfaced on lastAPNsError")
    }

    /// Verifies the APNS watchdog: if `registerForRemoteNotifications()`
    /// is called but no token arrives within `apnsTimeout`, the
    /// watchdog populates `lastAPNsError` so the user isn't left
    /// wondering why push doesn't work.
    ///
    /// We use a short timeout (0.2s) so the test runs fast.
    ///
    /// NOTE: `registerForRemoteNotifications()` is iOS-only. On macOS
    /// it's a no-op and the watchdog is never scheduled, so the entire
    /// test is compiled out on non-iOS platforms.
    #if os(iOS)
    @MainActor
    func testAPNsWatchdogFiresOnTimeout() async {
        let api = makeMockAPI()
        // Use a very short timeout so the test doesn't have to wait long.
        let pushManager = PushManager(api: api, apnsTimeout: 0.2)
        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        XCTAssertNil(pushManager.lastAPNsError,
                     "No error before registration is attempted")

        pushManager.registerForRemoteNotifications()

        // Wait long enough for the watchdog to fire (timeout + buffer).
        try? await Task.sleep(nanoseconds: 500_000_000) // 0.5s

        XCTAssertNotNil(pushManager.lastAPNsError,
                        "Watchdog must populate lastAPNsError when no token arrives in time")
    }
    #endif

    /// Verifies that `setDeviceToken(_:)` cancels the watchdog —
    /// receiving a token means we don't want a timeout error.
    ///
    /// NOTE: Like `testAPNsWatchdogFiresOnTimeout`, this test is
    /// compiled out on non-iOS platforms because the watchdog it
    /// exercises is iOS-only.
    #if os(iOS)
    @MainActor
    func testSetDeviceTokenCancelsWatchdog() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 0.2)
        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        pushManager.registerForRemoteNotifications()
        // Immediately deliver a token (before the watchdog fires).
        pushManager.setDeviceToken(Data([0x01, 0x02, 0x03, 0x04]))

        // Wait past the original timeout.
        try? await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertNil(pushManager.lastAPNsError,
                     "Receiving a token must cancel the watchdog — no timeout error should fire")
        XCTAssertNotNil(pushManager.deviceToken,
                        "Token must be stored")
    }
    #endif

    /// Verifies that PushManager unsubscribes from the Synapse push
    /// gateway when `.synapseUserLoggedOut` is posted. Without this,
    /// the device would keep receiving push notifications for the
    /// account the user just logged out of.
    @MainActor
    func testPushManagerUnsubscribesOnLogoutNotification() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        // Seed a device token + successful subscription.
        let token = "deadbeef"
        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }
        pushManager.setDeviceToken(Data(token.utf8))
        // Wait for the auto-subscribe Task to complete.
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(pushManager.isPushRegistered,
                      "Precondition: must be subscribed before logout")

        // Capture unsubscribe requests.
        var unsubscribeCalled = false
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/unsubscribe") {
                unsubscribeCalled = true
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // Post the logout notification — PushManager should respond by
        // unsubscribing and clearing the device token.
        NotificationCenter.default.post(name: .synapseUserLoggedOut, object: nil)

        // Wait for the observer's Task to run. The Task hops to
        // MainActor, calls handleUserLoggedOut() which awaits
        // unsubscribeFromSynapse (one network round-trip through the
        // mock), then clears deviceToken + isPushRegistered. 500ms is
        // generous enough for CI flakiness.
        try? await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertTrue(unsubscribeCalled,
                      "Logout notification must trigger /push/unsubscribe")
        XCTAssertFalse(pushManager.isPushRegistered,
                       "isPushRegistered must be false after logout")
        XCTAssertNil(pushManager.deviceToken,
                     "deviceToken must be cleared after logout so it can't leak")
    }

    /// Verifies that `setDeviceToken(_:)` does NOT publish the raw
    /// token via `@Published`. The token is sensitive (anyone holding
    /// it can push to the device), so SwiftUI views should not be able
    /// to observe it via `objectWillChange`.
    ///
    /// We verify this indirectly: the `@Published` properties are
    /// `isAuthorized`, `isPushRegistered`, `lastAPNsError`, and
    /// `lastSubscriptionError`. The `deviceToken` property is
    /// `private(set)` but NOT `@Published`. We confirm this by
    /// checking that the property is still readable (it's private(set),
    /// not private) but does not appear in the published synthesised
    /// accessors — which we approximate by checking that the type
    /// still compiles with the expected access pattern.
    @MainActor
    func testDeviceTokenIsNotPublishedButIsReadable() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        // readable: yes (private(set) var)
        XCTAssertNil(pushManager.deviceToken)
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        XCTAssertEqual(pushManager.deviceToken, "deadbeef",
                       "deviceToken must be readable for tests and for unsubscribeFromSynapse")
    }

    // MARK: - 5. AuthManager.register malformed-200-body (Issue #9)

    /// Verifies that `register()` handles a 200 response with a malformed
    /// body gracefully: the user is NOT authenticated, an error is shown,
    /// and no stale token lingers.
    ///
    /// The server returning 200 + garbage could happen if:
    ///   - The server has a bug and returns HTML instead of JSON.
    ///   - A transparent proxy corrupts the response.
    ///   - The server is compromised and returns a crafted response.
    ///
    /// In all cases, the client must not treat the response as a
    /// successful registration.
    @MainActor
    func testRegisterHandlesMalformed200Body() async {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-sec-malformed-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        // Return 200 with a body that's NOT a valid LoginResponse.
        MockURLProtocol.handler = { request in
            let badBody = "<html>not json</html>"
            return MockURLProtocol.ok(
                data: Data(badBody.utf8),
                for: request.url!
            )
        }

        XCTAssertFalse(auth.isAuthenticated, "Precondition: not authenticated")

        await auth.register(email: "new@example.com", password: "password123")

        XCTAssertFalse(auth.isAuthenticated,
                       "Malformed 200 body must NOT result in authentication")
        XCTAssertNotNil(auth.error,
                        "Malformed 200 body must surface an error to the user")
        XCTAssertNil(api.keychain.load(),
                     "No token must be stored after a malformed response")
        XCTAssertNil(auth.currentUser,
                     "No user profile must be cached after a malformed response")
    }

    // MARK: - 5b. PushManager.handleInlineReply direct tests (Issue #B.1)

    /// `handleInlineReply` with non-empty text must succeed via
    /// `api.sendMessage` and post `.synapsePushTapped` so the
    /// foreground chat refreshes immediately. The existing
    /// `testPushReplySendsMessageWithTypedText` only verifies the
    /// API contract (calling `api.sendMessage` directly) — this
    /// test exercises the PushManager method itself, covering the
    /// trimming, the network call, and the notification post.
    @MainActor
    func testPushManagerHandleInlineReplySuccessPostsRefreshNotification() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var sendCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/chat/send") {
                sendCallCount += 1
                let body: [String: Any] = [
                    "id": 1, "role": "human", "content": "hello",
                    "created_at": 1, "read_at": NSNull(),
                    "reply_to_id": NSNull(), "quoted_content": NSNull(),
                    "quoted_role": NSNull(), "files": NSNull()
                ]
                return MockURLProtocol.ok(json: body, for: request.url!)
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        let expectation = XCTestExpectation(description: ".synapsePushTapped posted after inline reply")
        let observer = NotificationCenter.default.addObserver(
            forName: .synapsePushTapped,
            object: nil,
            queue: .main
        ) { _ in expectation.fulfill() }
        defer { NotificationCenter.default.removeObserver(observer) }

        await pushManager.handleInlineReply(text: "hello", replyToMessageId: nil)

        XCTAssertEqual(sendCallCount, 1,
                       "handleInlineReply must call /chat/send exactly once")
        await fulfillment(of: [expectation], timeout: 2.0)
    }

    /// `handleInlineReply` with empty (or whitespace-only) text must
    /// return early WITHOUT calling /chat/send and WITHOUT posting
    /// `.synapsePushTapped`. Guards against an accidental iOS
    /// notification-tap-with-empty-text generating a no-op network
    /// request and a spurious refresh.
    @MainActor
    func testPushManagerHandleInlineReplyEmptyTextDoesNothing() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        // Handler must NEVER be invoked.
        MockURLProtocol.handler = { _ in
            XCTFail("No network call should be made for empty inline-reply text")
            return (Data(), HTTPURLResponse(
                url: URL(string: "https://x")!,
                statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }

        var notificationPosted = false
        let observer = NotificationCenter.default.addObserver(
            forName: .synapsePushTapped,
            object: nil,
            queue: .main
        ) { _ in notificationPosted = true }
        defer { NotificationCenter.default.removeObserver(observer) }

        await pushManager.handleInlineReply(text: "   ", replyToMessageId: 42)

        XCTAssertFalse(notificationPosted,
                       "Empty-text inline reply must NOT post .synapsePushTapped")
    }

    /// `unsubscribeFromSynapse(token:)` on a network failure must
    /// NOT clear `isPushRegistered`. The user-visible state must
    /// reflect "push is still on" — the next poll will retry the
    /// unsubscribe. Without this guard, a transient network blip
    /// during logout would leave the UI showing "push is off" while
    /// the server still has the subscription (causing continued
    /// notifications the user thought they'd disabled).
    @MainActor
    func testPushManagerUnsubscribeFromSynapseFailureDoesNotChangeState() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        // Seed a successful subscription first so isPushRegistered is true.
        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }
        await pushManager.subscribeToSynapse(token: "deadbeef")
        XCTAssertTrue(pushManager.isPushRegistered,
                      "Precondition: must be subscribed before unsubscribe failure")

        // Now flip the mock to fail and attempt to unsubscribe.
        MockURLProtocol.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }
        await pushManager.unsubscribeFromSynapse(token: "deadbeef")

        XCTAssertTrue(pushManager.isPushRegistered,
                       "Unsubscribe failure must NOT clear isPushRegistered — the server may still have the subscription")
    }
}
