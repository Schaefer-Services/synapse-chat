//
//  AuthSecurityV2ReviewTests.swift
//  Synapse ChatTests
//
//  Created by Auth & Security Review v2 on 29.06.26.
//
//  Regression tests for the "Auth & Security v2" review of:
//    - Synapse Chat/Managers/AuthManager.swift
//    - Synapse Chat/Managers/LoginRateLimiter.swift
//    - Synapse Chat/Managers/PushManager.swift
//    - Synapse Chat/Managers/FileDownloadManager.swift
//
//  Each test reproduces the original bug (showing it would have failed
//  before the fix) and verifies the fixed behaviour. Tests are
//  organised by the fix they cover:
//
//    Fix 1 (FileDownloadManager, HIGH):   path-traversal sanitisation
//                                         of the server-supplied filename.
//    Fix 2 (PushManager, MEDIUM):         duplicate-token re-subscribe skip.
//    Fix 3 (PushManager, MEDIUM):         subscribe/logout race rollback.
//
//  AuthManager and LoginRateLimiter were also reviewed; no remaining
//  issues were found in either (see the review report for details).
//

import XCTest
import UserNotifications
#if os(iOS)
import UIKit
#endif
@testable import Synapse_Chat

// MARK: - Test helpers (mirrors the mock infra in Synapse_ChatTests.swift)

/// Builds a URLSession whose requests are intercepted by `MockURLProtocol`.
private func makeMockSessionV2() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Builds a `SynapseAPI` wired to the mock URLSession and a unique
/// Keychain service so tests never clash with production keychain items
/// or with each other. See `Synapse_ChatTests.makeMockAPI` for the
/// rationale on isolating both the JWT keychain and the Mind-Key
/// keychain behind a per-call UUID.
private func makeMockAPIV2(service: String = "synapse-chat-v2-\(UUID().uuidString)") -> SynapseAPI {
    let keychain = KeychainHelper(service: service, key: "auth-token")
    let mindKeychain = KeychainHelper(service: service, key: "mind-key")
    return SynapseAPI(
        baseURL: URL(string: "https://test.synapse.local")!,
        session: makeMockSessionV2(),
        keychain: keychain,
        mindKeychain: mindKeychain
    )
}

// MARK: - AuthSecurityV2ReviewTests

final class AuthSecurityV2ReviewTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.handler = nil
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Fix 1: FileDownloadManager path-traversal sanitisation (HIGH)

    /// Verifies that a server-supplied filename containing path
    /// traversal sequences (`../`) is reduced to its last path
    /// component and written INSIDE the attachments directory.
    ///
    /// Before the fix, `URL.appendingPathComponent(filename)` treated
    /// the embedded `/` and `..` as path separators, so a filename
    /// like `"../evil.txt"` would resolve to `<caches>/evil.txt` —
    /// OUTSIDE the `synapse-attachments` subdirectory. A malicious or
    /// buggy backend could exploit this to overwrite app data (or,
    /// outside a sandbox, system files). The test uses `"../evil.txt"`
    /// specifically because it escapes exactly one level — making the
    /// `hasPrefix(attachmentsDir.path)` assertion FAIL without the
    /// fix (the standardized path lands in `<caches>/`, not in
    /// `<caches>/synapse-attachments/`).
    @MainActor
    func testFileDownloadManagerStripsPathTraversalFromFilename() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let manager = FileDownloadManager(api: api)

        let payload = Data([0x01, 0x02, 0x03, 0x04])
        MockURLProtocol.handler = { request in
            XCTAssertTrue(request.url!.path.contains("/chat/file/42"),
                          "Download must hit /chat/file/<id>")
            return MockURLProtocol.ok(data: payload, for: request.url!)
        }

        let maliciousFile = ChatFile(
            id: 42, message_id: 1,
            filename: "../evil.txt",
            mime_type: "application/octet-stream", file_size: 4
        )
        let localURL = try await manager.downloadAndCache(maliciousFile)

        // CRITICAL: the written file must live INSIDE the attachments
        // directory, not escape it via the `..` segment. Without the
        // fix, the standardized path would be `<caches>/evil.txt`
        // (one level above the attachments directory), and this
        // assertion would FAIL.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let attachmentsDir = caches.appendingPathComponent("synapse-attachments", isDirectory: true)
            .standardizedFileURL
        let writtenStandardized = localURL.standardizedFileURL
        XCTAssertTrue(writtenStandardized.path.hasPrefix(attachmentsDir.path),
                      "Path-traversal filename must be sanitised — written file escaped the attachments directory (got \(writtenStandardized.path))")
        XCTAssertEqual(localURL.lastPathComponent, "evil.txt",
                       "Only the last path component should survive sanitisation")

        // The file must actually exist at the (sanitised) URL.
        XCTAssertTrue(FileManager.default.fileExists(atPath: localURL.path),
                      "Sanitised file must exist on disk")
        let written = try Data(contentsOf: localURL)
        XCTAssertEqual(written, payload, "File contents must match the downloaded bytes")

        // Clean up.
        try? FileManager.default.removeItem(at: localURL)
    }

    /// Verifies that a multi-level traversal (`"../../evil.txt"`) is
    /// also sanitised. Same attack vector as the previous test, but
    /// escaping two levels — which would land in `<container>/Library/`
    /// without the fix.
    @MainActor
    func testFileDownloadManagerStripsMultiLevelPathTraversal() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let manager = FileDownloadManager(api: api)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(data: Data([0xff]), for: request.url!)
        }

        let maliciousFile = ChatFile(
            id: 8, message_id: 1,
            filename: "../../evil.bin",
            mime_type: "application/octet-stream", file_size: 1
        )
        let localURL = try await manager.downloadAndCache(maliciousFile)

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let attachmentsDir = caches.appendingPathComponent("synapse-attachments", isDirectory: true)
            .standardizedFileURL
        XCTAssertTrue(localURL.standardizedFileURL.path.hasPrefix(attachmentsDir.path),
                      "Multi-level path traversal must be sanitised — written file escaped (got \(localURL.standardizedFileURL.path))")
        XCTAssertEqual(localURL.lastPathComponent, "evil.bin",
                       "Only the last path component should survive sanitisation")

        try? FileManager.default.removeItem(at: localURL)
    }

    /// Verifies that `..` and `.` filenames (which would resolve to the
    /// parent directory or the directory itself) are rejected and fall
    /// back to the safe `attachment-<id>` default.
    @MainActor
    func testFileDownloadManagerRejectsDotAndDotDotFilenames() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let manager = FileDownloadManager(api: api)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(data: Data([0xaa]), for: request.url!)
        }

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let attachmentsDir = caches.appendingPathComponent("synapse-attachments", isDirectory: true)
            .standardizedFileURL

        // Use distinct ids so each iteration produces a distinct fallback name.
        let cases: [(String, Int)] = [("..", 1001), (".", 1002)]
        for (badName, fileId) in cases {
            manager.clearCache()  // ensure a clean directory each iteration

            let file = ChatFile(
                id: fileId, message_id: 1, filename: badName,
                mime_type: "application/octet-stream", file_size: 1
            )
            let localURL = try await manager.downloadAndCache(file)

            XCTAssertTrue(localURL.standardizedFileURL.path.hasPrefix(attachmentsDir.path),
                          "Filename '\(badName)' must not escape the attachments directory (got \(localURL.path))")
            XCTAssertEqual(localURL.lastPathComponent, "attachment-\(fileId)",
                           "Filename '\(badName)' must fall back to 'attachment-\(fileId)'")
        }

        manager.clearCache()
    }

    /// Verifies that an empty filename falls back to the safe default
    /// rather than producing an empty path component (which
    /// `appendingPathComponent("")` treats as a trailing slash, i.e.
    /// the directory itself).
    @MainActor
    func testFileDownloadManagerHandlesEmptyFilename() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let manager = FileDownloadManager(api: api)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(data: Data([0xbb]), for: request.url!)
        }

        let file = ChatFile(
            id: 9001, message_id: 1, filename: "",
            mime_type: "application/octet-stream", file_size: 1
        )
        let localURL = try await manager.downloadAndCache(file)
        XCTAssertEqual(localURL.lastPathComponent, "attachment-9001",
                       "Empty filename must fall back to 'attachment-<id>'")

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let attachmentsDir = caches.appendingPathComponent("synapse-attachments", isDirectory: true)
            .standardizedFileURL
        XCTAssertTrue(localURL.standardizedFileURL.path.hasPrefix(attachmentsDir.path),
                      "Empty filename must not escape the attachments directory")

        try? FileManager.default.removeItem(at: localURL)
    }

    /// Regression guard: the sanitisation must NOT mangle ordinary,
    /// well-formed filenames. A plain `"report.pdf"` must round-trip
    /// to `"report.pdf"` on disk — otherwise the preview UI would
    /// show a confusing `attachment-<id>` name for every download.
    @MainActor
    func testFileDownloadManagerSanitisationPreservesOrdinaryFilenames() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let manager = FileDownloadManager(api: api)

        MockURLProtocol.handler = { request in
            MockURLProtocol.ok(data: Data([0x01]), for: request.url!)
        }

        // Representative sample of legal filenames the backend returns.
        let cases: [(String, Int)] = [
            ("screenshot.png", 1),
            ("report.final.pdf", 2),
            ("README", 3),                       // extensionless
            (".hidden", 4),                      // dotfile
            ("café résumé.pdf", 5),              // Unicode
            ("with space.txt", 6)                // embedded space
        ]

        for (filename, fileId) in cases {
            manager.clearCache()
            let file = ChatFile(
                id: fileId, message_id: 1, filename: filename,
                mime_type: "application/octet-stream", file_size: 1
            )
            let localURL = try await manager.downloadAndCache(file)
            XCTAssertEqual(localURL.lastPathComponent, filename,
                           "Ordinary filename '\(filename)' must be preserved verbatim (got \(localURL.lastPathComponent))")
            try? FileManager.default.removeItem(at: localURL)
        }
        manager.clearCache()
    }

    // MARK: - Fix 2: PushManager duplicate-token re-subscribe skip (MEDIUM)

    /// Verifies that `setDeviceToken` does NOT re-subscribe when APNS
    /// re-delivers the same token AND `isPushRegistered` is already
    /// `true`.
    ///
    /// Before the fix, every token re-delivery (which APNS does on
    /// every app launch, every device unlock, etc.) kicked off a
    /// redundant `POST /push/subscribe` request — generating steady
    /// server load and cellular traffic for zero benefit.
    @MainActor
    func testSetDeviceTokenSkipsResubscribeOnDuplicateToken() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var subscribeCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/subscribe") {
                subscribeCallCount += 1
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // First delivery — must subscribe.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)  // let the auto-subscribe complete
        XCTAssertEqual(subscribeCallCount, 1, "First token delivery must subscribe")
        XCTAssertTrue(pushManager.isPushRegistered, "Precondition: must be subscribed")
        XCTAssertEqual(pushManager.deviceToken, "deadbeef")

        // Second delivery of the SAME token — must NOT re-subscribe.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 1,
                       "Duplicate token delivery must NOT trigger a re-subscribe (Fix 2)")
        XCTAssertTrue(pushManager.isPushRegistered,
                      "isPushRegistered must remain true after duplicate delivery")
    }

    /// Verifies that Fix 2 does NOT suppress a retry when the previous
    /// subscribe FAILED. A transient server error shouldn't permanently
    /// disable push just because APNS keeps re-delivering the same
    /// token — the next delivery must re-attempt the subscribe.
    @MainActor
    func testSetDeviceTokenStillResubscribesAfterPriorFailure() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var subscribeCallCount = 0
        var nextSubscribeShouldFail = true
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/subscribe") {
                subscribeCallCount += 1
                if nextSubscribeShouldFail {
                    return MockURLProtocol.error(status: 500, body: "boom", for: request.url!)
                }
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // First delivery — subscribe fails (server 500).
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 1)
        XCTAssertFalse(pushManager.isPushRegistered,
                       "Failed subscribe must NOT set isPushRegistered")
        XCTAssertNotNil(pushManager.lastSubscriptionError,
                        "Failed subscribe must surface an error")

        // Second delivery of the SAME token — must retry (not skip),
        // because isPushRegistered is false.
        nextSubscribeShouldFail = false
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 2,
                       "Duplicate token must still retry subscribe when the prior attempt failed (Fix 2 doesn't suppress retries)")
        XCTAssertTrue(pushManager.isPushRegistered,
                      "Successful retry must set isPushRegistered")
        XCTAssertNil(pushManager.lastSubscriptionError,
                     "Successful retry must clear the prior error")
    }

    /// Verifies that Fix 2 does NOT skip when the token actually
    /// changes. APNS rarely rotates tokens, but when it does (e.g.
    /// after a device restore), the new token must be subscribed.
    @MainActor
    func testSetDeviceTokenResubscribesWhenTokenChanges() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var subscribeCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/subscribe") {
                subscribeCallCount += 1
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 1)
        XCTAssertEqual(pushManager.deviceToken, "deadbeef")

        // Different token — must subscribe even though isPushRegistered
        // was already true.
        pushManager.setDeviceToken(Data([0xca, 0xfe, 0xba, 0xbe]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 2,
                       "A changed token must trigger a fresh subscribe (Fix 2 only skips when token is unchanged)")
        XCTAssertEqual(pushManager.deviceToken, "cafebabe")
        XCTAssertTrue(pushManager.isPushRegistered)
    }

    // MARK: - Fix 3: PushManager subscribe/logout race rollback (MEDIUM)

    /// Verifies the Fix 3 rollback: if `deviceToken` is cleared (by
    /// logout) BEFORE the auto-subscribe's network call completes, the
    /// subscribe's `isPushRegistered = true` must be rolled back to
    /// `false`, and a defensive unsubscribe must be sent so the server
    /// doesn't keep a stale subscription for the logged-out device.
    ///
    /// We exercise the rollback deterministically by calling
    /// `autoSubscribe(token:)` directly AFTER logout has already
    /// cleared `deviceToken`. This reproduces the post-await state
    /// that the race would produce (subscribe completes, finds
    /// `deviceToken == nil`), without relying on timing-sensitive
    /// concurrent execution.
    ///
    /// Without Fix 3, `autoSubscribe` would just call
    /// `subscribeToSynapse` and leave `isPushRegistered = true` —
    /// the assertion on `isPushRegistered == false` would fail.
    @MainActor
    func testAutoSubscribeRollsBackWhenDeviceTokenClearedBeforeSubscribeCompletes() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var subscribeCallCount = 0
        var unsubscribeCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/subscribe") {
                subscribeCallCount += 1
            } else if request.url!.path.contains("/push/unsubscribe") {
                unsubscribeCallCount += 1
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // Step 1: setDeviceToken — subscribes successfully.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 1, "Precondition: initial subscribe must fire")
        XCTAssertTrue(pushManager.isPushRegistered, "Precondition: must be subscribed")
        XCTAssertEqual(pushManager.deviceToken, "deadbeef")

        // Step 2: logout — clears deviceToken and unsubscribes.
        // The 500ms wait matches the existing
        // `testPushManagerUnsubscribesOnLogoutNotification` pattern and
        // gives the notification observer's `Task { @MainActor in ... }`
        // enough time to run `handleUserLoggedOut` (one network round-trip
        // through the mock) on a slow CI.
        NotificationCenter.default.post(name: .synapseUserLoggedOut, object: nil)
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertGreaterThanOrEqual(unsubscribeCallCount, 1,
                                     "Precondition: logout must unsubscribe")
        XCTAssertNil(pushManager.deviceToken,
                     "Precondition: logout must clear deviceToken")
        XCTAssertFalse(pushManager.isPushRegistered,
                       "Precondition: logout must clear isPushRegistered")

        // Step 3: simulate the in-flight auto-subscribe completing
        // AFTER logout. In the real race this happens because the
        // subscribe network call was awaiting while logout ran; here
        // we call autoSubscribe directly to test the rollback logic
        // deterministically.
        await pushManager.autoSubscribe(token: "deadbeef")

        // Step 4: verify the rollback.
        // autoSubscribe called subscribeToSynapse (subscribeCallCount
        // = 2), which optimistically set isPushRegistered = true. The
        // Fix 3 rollback then checked deviceToken, found it nil
        // (cleared by logout), and:
        //   - reset isPushRegistered = false
        //   - sent a defensive unsubscribe
        XCTAssertEqual(subscribeCallCount, 2,
                       "autoSubscribe must call subscribeToSynapse")
        XCTAssertGreaterThanOrEqual(unsubscribeCallCount, 2,
                                    "Fix 3 must trigger a defensive unsubscribe after the rollback (logout's own unsubscribe + the rollback's defensive unsubscribe)")
        XCTAssertFalse(pushManager.isPushRegistered,
                       "CRITICAL: isPushRegistered must NOT be flipped back to true after logout — Fix 3 rolls it back")
        XCTAssertNil(pushManager.deviceToken,
                     "deviceToken must remain nil after the rollback")
    }

    /// Companion: verifies that when `deviceToken` is still set (no
    /// logout happened), `autoSubscribe` does NOT roll back — the
    /// subscribe result stands. This guards against the rollback
    /// being too aggressive and undoing legitimate subscribes.
    @MainActor
    func testAutoSubscribeDoesNotRollBackWhenDeviceTokenStillSet() async throws {
        let api = makeMockAPIV2()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var subscribeCallCount = 0
        var unsubscribeCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/subscribe") {
                subscribeCallCount += 1
            } else if request.url!.path.contains("/push/unsubscribe") {
                unsubscribeCallCount += 1
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // Seed a device token directly (simulating a prior
        // setDeviceToken) WITHOUT going through the auto-subscribe
        // path, so we can call autoSubscribe ourselves.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        let initialSubscribeCount = subscribeCallCount
        let initialUnsubscribeCount = unsubscribeCallCount

        // Call autoSubscribe directly. deviceToken is still set, so
        // the rollback must NOT fire.
        await pushManager.autoSubscribe(token: "deadbeef")

        XCTAssertEqual(subscribeCallCount, initialSubscribeCount + 1,
                       "autoSubscribe must call subscribeToSynapse once")
        XCTAssertEqual(unsubscribeCallCount, initialUnsubscribeCount,
                       "No defensive unsubscribe when deviceToken is still set — the subscribe is legitimate")
        XCTAssertTrue(pushManager.isPushRegistered,
                      "isPushRegistered must remain true — the rollback must not fire when deviceToken is set")
        XCTAssertEqual(pushManager.deviceToken, "deadbeef",
                       "deviceToken must remain set")
    }
}
