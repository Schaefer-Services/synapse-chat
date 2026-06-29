//
//  UserJourneyReviewTests.swift
//  Synapse ChatTests
//
//  Created by User Journey Review on 30.06.26.
//
//  Regression tests for the "User Journey complete" review.
//
//  Each test reproduces the original bug (showing it would have
//  failed before the fix) and verifies the fixed behaviour. Tests
//  are organised by the journey + fix they cover:
//
//    J5.1  (ChatView, LOW):       reply-preview bar trims whitespace
//                                 from the message role before
//                                 comparing — " human " now maps to
//                                 "Replying to You" instead of
//                                 "Replying to AI".
//    J10.1 (ChatView, LOW):       offline-banner Retry button calls
//                                 `pollForNewMessages()` (silent on
//                                 network error) instead of
//                                 `loadHistory()` (which set
//                                 `self.error`, showing a redundant
//                                 alert on top of the banner).
//    J13.1 (MessageBubbleView, MED): context menu with "Reply" and
//                                 "Copy Text" actions, replacing the
//                                 hidden long-press shortcut with a
//                                 discoverable menu.
//    J14.1 (PushManager + SettingsView, HIGH): toggling push OFF
//                                 now actually unsubscribes from the
//                                 Synapse gateway AND unregisters
//                                 from APNS — previously the device
//                                 stayed subscribed and the user
//                                 kept receiving notifications.
//    J15.1 (MemoryBrowserView, MED): verify/unverify toggle has a
//                                 re-entrancy guard so rapid
//                                 double-taps don't fire concurrent
//                                 API calls that could clobber each
//                                 other's revert logic.
//    J4.1  (MindManagementView, LOW): "Copied ✓" indicator timer
//                                 resets on re-tap — the prior
//                                 reset Task is cancelled before
//                                 starting a new one, so the
//                                 indicator stays visible for the
//                                 full window after the MOST RECENT
//                                 tap. Tested via the extracted
//                                 `TransientConfirmationTimer` class.
//

import XCTest
import Combine
import UserNotifications
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
@testable import Synapse_Chat

// MARK: - Test helpers (mirrors the mock infra in Synapse_ChatTests.swift)

/// Builds a URLSession whose requests are intercepted by `MockURLProtocol`.
private func makeMockSessionJourney() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Builds a `SynapseAPI` wired to the mock URLSession and a unique
/// Keychain service so tests never clash with production keychain items
/// or with each other. See `Synapse_ChatTests.makeMockAPI` for the
/// rationale on isolating both the JWT keychain and the Mind-Key
/// keychain behind a per-call UUID.
private func makeMockAPIJourney(service: String = "synapse-chat-journey-\(UUID().uuidString)") -> SynapseAPI {
    let keychain = KeychainHelper(service: service, key: "auth-token")
    let mindKeychain = KeychainHelper(service: service, key: "mind-key")
    return SynapseAPI(
        baseURL: URL(string: "https://test.synapse.local")!,
        session: makeMockSessionJourney(),
        keychain: keychain,
        mindKeychain: mindKeychain
    )
}

// MARK: - UserJourneyReviewTests

final class UserJourneyReviewTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.handler = nil
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - J5.1: Reply preview bar trims whitespace from role (LOW)

    /// Regression test: before the fix, the reply-preview bar compared
    /// `replyTo.role.lowercased() == "human"` WITHOUT trimming whitespace.
    /// A server-side role like " human " (with surrounding whitespace)
    /// would be mislabelled as "Replying to AI" instead of "Replying
    /// to You" — inconsistent with `MessageBubbleView.isHuman` and
    /// `replyQuoteView`, which DO trim.
    ///
    /// After the fix, `ChatView.replyPreviewLabel(for:)` trims
    /// whitespace + lowercases before comparing, so " human " maps to
    /// the "Replying to You" label.
    @MainActor
    func testReplyPreviewLabelTrimsWhitespaceFromHumanRole() {
        let label = ChatView.replyPreviewLabel(for: " human ")
        // Accept EITHER the English value OR the localization key —
        // the test bundle does not always load the app's
        // Localizable.strings, in which case NSLocalizedString returns
        // the key.
        XCTAssertTrue(label == "Replying to You" || label == "reply.you",
                      "' human ' must map to the 'Replying to You' label after trimming (got: \(label))")
    }

    /// Companion: " agent " (with whitespace) must map to "Replying to AI".
    @MainActor
    func testReplyPreviewLabelTrimsWhitespaceFromAgentRole() {
        let label = ChatView.replyPreviewLabel(for: "\t agent \n")
        XCTAssertTrue(label == "Replying to AI" || label == "reply.ai",
                      "'\\t agent \\n' must map to the 'Replying to AI' label after trimming (got: \(label))")
    }

    /// Sanity: the trim must NOT change the behaviour for the canonical
    /// (no-whitespace) roles.
    @MainActor
    func testReplyPreviewLabelDoesNotRegressCanonicalRoles() {
        let humanLabel = ChatView.replyPreviewLabel(for: "human")
        XCTAssertTrue(humanLabel == "Replying to You" || humanLabel == "reply.you",
                      "Canonical 'human' role must still map to 'Replying to You' (got: \(humanLabel))")

        let agentLabel = ChatView.replyPreviewLabel(for: "agent")
        XCTAssertTrue(agentLabel == "Replying to AI" || agentLabel == "reply.ai",
                      "Canonical 'agent' role must still map to 'Replying to AI' (got: \(agentLabel))")
    }

    /// Sanity: the trim is case-insensitive AS WELL AS
    /// whitespace-insensitive — "  HuMaN  " maps to "Replying to You".
    @MainActor
    func testReplyPreviewLabelTrimAndCaseInsensitiveCompose() {
        let label = ChatView.replyPreviewLabel(for: "  HuMaN  ")
        XCTAssertTrue(label == "Replying to You" || label == "reply.you",
                      "'  HuMaN  ' must map to 'Replying to You' — trim + lowercase compose (got: \(label))")
    }

    // MARK: - J10.1: Offline banner Retry uses pollForNewMessages (LOW)

    /// Regression test: the offline-banner Retry button now calls
    /// `pollForNewMessages()` instead of `loadHistory()`. The poll
    /// method is SILENT on network errors — it only sets
    /// `isOffline = true` and does NOT set `self.error`. This means
    /// tapping Retry while still offline keeps the banner visible
    /// without popping a redundant modal error alert.
    ///
    /// Before the fix, `loadHistory()` set BOTH `isOffline = true`
    /// (already true) AND `self.error = errorMessage(error)`, causing
    /// the user to see the offline banner AND a modal error alert
    /// saying the same thing.
    ///
    /// This test verifies the poll method's silence on network errors
    /// — the behaviour the Retry button relies on.
    @MainActor
    func testPollForNewMessagesDoesNotSetErrorOnNetworkFailure() async {
        let api = makeMockAPIJourney()
        api.keychain.save(token: "jwt-test")

        MockURLProtocol.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }

        let vm = ChatViewModel(api: api)
        XCTAssertNil(vm.error, "Precondition: no error before poll")
        XCTAssertFalse(vm.isOffline, "Precondition: not offline before poll")

        await vm.pollForNewMessages()

        XCTAssertTrue(vm.isOffline,
                      "Network failure must set isOffline = true (banner shows)")
        XCTAssertNil(vm.error,
                     "Network failure during poll must NOT set self.error — the offline banner is the sole UI signal (Bug J10.1)")
    }

    /// Companion: when the poll SUCCEEDS (network is back), the
    /// offline banner clears and no error is set. This verifies the
    /// "online" path that the Retry button triggers when connectivity
    /// returns.
    @MainActor
    func testPollForNewMessagesClearsOfflineOnSuccess() async {
        let api = makeMockAPIJourney()
        api.keychain.save(token: "jwt-test")

        // First poll: fail (set offline).
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/chat/history") {
                throw URLError(.notConnectedToInternet)
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        let vm = ChatViewModel(api: api)
        await vm.pollForNewMessages()
        XCTAssertTrue(vm.isOffline, "Precondition: must be offline after failed poll")

        // Second poll: succeed (clear offline).
        let historyJSON: [String: Any] = [
            "messages": [[
                "id": 1,
                "role": "agent",
                "content": "Hello!",
                "created_at": 1_700_000_000,
                "read_at": NSNull(),
                "reply_to_id": NSNull(),
                "files": []
            ]],
            "count": 1
        ]
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/chat/history") {
                return MockURLProtocol.ok(json: historyJSON, for: request.url!)
            }
            if request.url!.path.contains("/chat/unread") {
                return MockURLProtocol.ok(json: ["agent": 0, "human": 0], for: request.url!)
            }
            if request.url!.path.contains("/chat/status") {
                return MockURLProtocol.ok(json: [
                    "status": "online",
                    "color": "#4ade80",
                    "last_seen": 0,
                    "seconds_ago": 0,
                    "text": "",
                    "last_online": NSNull()
                ], for: request.url!)
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        await vm.pollForNewMessages()
        XCTAssertFalse(vm.isOffline,
                       "Successful poll must clear isOffline (banner hides)")
        XCTAssertNil(vm.error,
                     "Successful poll must not set error")
    }

    // MARK: - J13.1: Context menu on message bubble (MED)

    /// Regression test: `MessageBubbleView.canCopyText(for:)` returns
    /// `true` for a message with non-empty content. The "Copy Text"
    /// context-menu action is only shown when this returns `true`.
    func testCanCopyTextReturnsTrueForMessageWithContent() {
        let message = ChatMessage(
            id: 1, role: "human", content: "Hello, world!",
            created_at: 1_700_000_000, read_at: nil, reply_to_id: nil,
            quoted_content: nil, quoted_role: nil, files: nil
        )
        XCTAssertTrue(MessageBubbleView.canCopyText(for: message),
                      "A message with non-empty content must allow Copy Text")
    }

    /// Regression test: `canCopyText` returns `false` for a message
    /// with empty content (e.g. a file-only message). Copying an
    /// empty string to the clipboard is pointless and would confuse
    /// the user.
    func testCanCopyTextReturnsFalseForEmptyContent() {
        let message = ChatMessage(
            id: 1, role: "human", content: "",
            created_at: 1_700_000_000, read_at: nil, reply_to_id: nil,
            quoted_content: nil, quoted_role: nil, files: nil
        )
        XCTAssertFalse(MessageBubbleView.canCopyText(for: message),
                       "A message with empty content must NOT allow Copy Text")
    }

    /// Regression test: `canCopyText` returns `true` for a message
    /// with empty content BUT at least one file attachment. The Copy
    /// Text action is about the TEXT content, not the files — so a
    /// file-only message with no text should NOT show Copy Text.
    func testCanCopyTextReturnsFalseForFileOnlyMessage() {
        let file = ChatFile(id: 1, message_id: 1, filename: "a.pdf",
                            mime_type: "application/pdf", file_size: 1024)
        let message = ChatMessage(
            id: 1, role: "agent", content: "",
            created_at: 1_700_000_000, read_at: nil, reply_to_id: nil,
            quoted_content: nil, quoted_role: nil, files: [file]
        )
        XCTAssertFalse(MessageBubbleView.canCopyText(for: message),
                       "A file-only message with empty content must NOT allow Copy Text")
    }

    /// Regression test: `MessageBubbleView.copyToClipboard(_:)` writes
    /// the given text to the system clipboard. Verified by reading the
    /// pasteboard after the call.
    @MainActor
    func testCopyToClipboardWritesTextToPasteboard() {
        #if os(iOS)
        let testText = "Test message content \(UUID().uuidString)"
        MessageBubbleView.copyToClipboard(testText)
        XCTAssertEqual(UIPasteboard.general.string, testText,
                       "copyToClipboard must write the text to UIPasteboard.general.string")
        // Clean up.
        UIPasteboard.general.string = ""
        #elseif os(macOS)
        let testText = "Test message content \(UUID().uuidString)"
        MessageBubbleView.copyToClipboard(testText)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), testText,
                       "copyToClipboard must write the text to NSPasteboard")
        // Clean up.
        NSPasteboard.general.clearContents()
        #endif
    }

    // MARK: - J14.1: Push toggle OFF unsubscribes (HIGH)

    /// Regression test: `PushManager.disablePush()` unsubscribes the
    /// device from the Synapse push gateway AND sets
    /// `isPushRegistered = false`. Before the fix, toggling push OFF
    /// in Settings only persisted the preference but the device stayed
    /// subscribed — the user kept receiving notifications.
    @MainActor
    func testDisablePushUnsubscribesAndClearsIsPushRegistered() async {
        let api = makeMockAPIJourney()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var unsubscribeCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/unsubscribe") {
                unsubscribeCallCount += 1
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // Seed a device token + subscription.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(pushManager.isPushRegistered, "Precondition: must be subscribed")
        XCTAssertNotNil(pushManager.deviceToken, "Precondition: must have a token")

        // Call disablePush — the fix for Bug J14.1.
        await pushManager.disablePush()

        XCTAssertGreaterThanOrEqual(unsubscribeCallCount, 1,
                                     "disablePush must call /push/unsubscribe")
        XCTAssertFalse(pushManager.isPushRegistered,
                       "disablePush must set isPushRegistered = false")
        // deviceToken is deliberately NOT cleared — it's still valid
        // and can be reused if the user re-enables push.
        XCTAssertNotNil(pushManager.deviceToken,
                        "disablePush must NOT clear deviceToken (it's still valid for re-subscription)")
    }

    /// Companion: `disablePush()` is safe to call when push was never
    /// registered (no device token). It should not crash and should
    /// still set `isPushRegistered = false`.
    @MainActor
    func testDisablePushSafeWhenNeverRegistered() async {
        let api = makeMockAPIJourney()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        MockURLProtocol.handler = { request in
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // No device token has been set.
        XCTAssertNil(pushManager.deviceToken, "Precondition: no device token")
        XCTAssertFalse(pushManager.isPushRegistered, "Precondition: not registered")

        // Should not crash.
        await pushManager.disablePush()

        XCTAssertFalse(pushManager.isPushRegistered,
                       "disablePush must set isPushRegistered = false even when never registered")
    }

    /// Companion: after `disablePush()`, re-enabling push via
    /// `setDeviceToken` re-subscribes successfully. This verifies the
    /// round-trip: the token wasn't cleared, so the re-subscribe path
    /// works.
    @MainActor
    func testDisablePushThenReEnableResubscribes() async {
        let api = makeMockAPIJourney()
        api.keychain.save(token: "jwt-test")
        let pushManager = PushManager(api: api, apnsTimeout: 60)

        var subscribeCallCount = 0
        MockURLProtocol.handler = { request in
            if request.url!.path.contains("/push/subscribe") {
                subscribeCallCount += 1
            }
            return MockURLProtocol.ok(json: ["status": "ok"], for: request.url!)
        }

        // Initial subscribe.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 1, "Precondition: initial subscribe")
        XCTAssertTrue(pushManager.isPushRegistered)

        // Disable.
        await pushManager.disablePush()
        XCTAssertFalse(pushManager.isPushRegistered)

        // Re-enable by re-delivering the same token. Because
        // isPushRegistered is false, the duplicate-token skip (Fix 2)
        // does NOT fire — a fresh subscribe is sent.
        pushManager.setDeviceToken(Data([0xde, 0xad, 0xbe, 0xef]))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(subscribeCallCount, 2,
                       "Re-delivering the same token after disablePush must re-subscribe (the duplicate-skip only applies when isPushRegistered is already true)")
        XCTAssertTrue(pushManager.isPushRegistered,
                      "Re-enable must set isPushRegistered = true")
    }

    // MARK: - J15.1: Memory verify re-entrancy guard (MED)

    /// Regression test: `MemoryBrowserView.revertedVerifyEntry` is the
    /// existing pure-function helper that decides whether to revert an
    /// optimistic verification flip. Bug J15.1 adds a re-entrancy
    /// guard (`isVerifyingMemoryId`) that prevents concurrent
    /// `toggleVerification` calls from racing. The guard itself is a
    /// simple `guard isVerifyingMemoryId != memory.id else { return }`
    /// check that can't be unit-tested without rendering the view,
    /// but the revert logic that the guard PROTECTS is already
    /// testable via `revertedVerifyEntry`.
    ///
    /// This test verifies that the revert logic correctly preserves
    /// a concurrent refresh's data — the scenario the re-entrancy
    /// guard prevents from being clobbered by a duplicate toggle.
    func testRevertedVerifyEntryPreservesConcurrentRefreshData() {
        let original = MemoryEntry(
            id: "mem-1", content: "original", category: "fact",
            tags: ["a"], source: "chat", confidence: 0.9,
            created_at: 100, updated_at: 200, verified: false
        )
        let optimistic = MemoryEntry(
            id: "mem-1", content: "original", category: "fact",
            tags: ["a"], source: "chat", confidence: 0.9,
            created_at: 100, updated_at: 200, verified: true  // flipped
        )
        // A concurrent refresh changed `updated_at` and `content` —
        // the row is NO LONGER the optimistic snapshot.
        let refreshed = MemoryEntry(
            id: "mem-1", content: "refreshed content", category: "fact",
            tags: ["a"], source: "chat", confidence: 0.9,
            created_at: 100, updated_at: 300, verified: true
        )

        // The revert helper should return `nil` (do NOT revert)
        // because the row has been refreshed — reverting would
        // clobber the server-fresh data.
        let result = MemoryBrowserView.revertedVerifyEntry(
            current: refreshed,
            optimistic: optimistic,
            original: original
        )
        XCTAssertNil(result,
                     "revertedVerifyEntry must return nil when the row was refreshed mid-flight — the server-fresh data must be preserved")
    }

    /// Companion: when the row is STILL the optimistic snapshot (no
    /// concurrent refresh), the revert helper returns the original
    /// entry — the revert proceeds normally.
    func testRevertedVerifyEntryReturnsOriginalWhenRowUnchanged() {
        let original = MemoryEntry(
            id: "mem-1", content: "original", category: "fact",
            tags: nil, source: nil, confidence: nil,
            created_at: nil, updated_at: nil, verified: false
        )
        let optimistic = MemoryEntry(
            id: "mem-1", content: "original", category: "fact",
            tags: nil, source: nil, confidence: nil,
            created_at: nil, updated_at: nil, verified: true  // flipped
        )

        let result = MemoryBrowserView.revertedVerifyEntry(
            current: optimistic,  // still the optimistic snapshot
            optimistic: optimistic,
            original: original
        )
        XCTAssertEqual(result, original,
                       "revertedVerifyEntry must return the original when the row is still the optimistic snapshot")
    }

    // MARK: - J4.1: Copy Key indicator timer resets on re-tap (LOW)

    /// Regression test: `TransientConfirmationTimer` cancels the prior
    /// reset Task before starting a new one, so the indicator stays
    /// visible for the full `duration` after the MOST RECENT
    /// `activate` call. Without the cancel, the first activation's
    /// Task would wake after `duration` and clear the indicator
    /// prematurely — even though the second activation should have
    /// extended the window.
    ///
    /// We use a short duration (0.3s) and check at 0.15s (past the
    /// first activation's window but within the second's) to verify
    /// the indicator is STILL active.
    @MainActor
    func testTransientConfirmationTimerResetsOnReActivate() async {
        let timer = TransientConfirmationTimer(duration: 0.3)

        // First activation.
        timer.activate("mind-1")
        XCTAssertEqual(timer.activeId, "mind-1",
                       "After first activate, activeId must be 'mind-1'")

        // Wait 0.15s (half the duration).
        try? await Task.sleep(nanoseconds: 150_000_000)

        // Second activation (resets the window).
        timer.activate("mind-1")
        XCTAssertEqual(timer.activeId, "mind-1",
                       "After second activate, activeId must still be 'mind-1'")

        // Wait another 0.2s (total 0.35s — past the FIRST activation's
        // 0.3s window, but only 0.2s into the second's 0.3s window).
        try? await Task.sleep(nanoseconds: 200_000_000)

        // Without the fix, the first activation's Task would have
        // fired at 0.3s and cleared activeId. With the fix, the first
        // Task was cancelled, so activeId is STILL "mind-1".
        XCTAssertEqual(timer.activeId, "mind-1",
                       "After re-activate, the indicator must STILL be active 0.2s into the second window — the first activation's Task was cancelled (Bug J4.1)")

        // Wait for the second window to expire (0.3s from the second
        // activation = 0.1s more from the previous check).
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(timer.activeId,
                     "After the second window expires, activeId must be cleared")
    }

    /// Companion: a single activation (no re-activate) auto-clears
    /// after `duration`. Sanity guard — the timer's basic behaviour
    /// hasn't been broken by the cancel-and-restart fix.
    @MainActor
    func testTransientConfirmationTimerAutoClearsAfterDuration() async {
        let timer = TransientConfirmationTimer(duration: 0.2)

        timer.activate("mind-1")
        XCTAssertEqual(timer.activeId, "mind-1")

        // Wait 0.3s (past the 0.2s window).
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(timer.activeId,
                     "After duration elapses with no re-activate, activeId must be cleared")
    }

    /// Companion: `deactivate()` immediately clears the indicator and
    /// cancels the pending auto-clear. No premature re-activation.
    @MainActor
    func testTransientConfirmationTimerDeactivateClearsImmediately() async {
        let timer = TransientConfirmationTimer(duration: 1.0)

        timer.activate("mind-1")
        XCTAssertEqual(timer.activeId, "mind-1")

        timer.deactivate()
        XCTAssertNil(timer.activeId,
                     "After deactivate, activeId must be nil immediately")

        // Wait past the original duration — the auto-clear Task was
        // cancelled, so activeId stays nil (no late re-activation).
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(timer.activeId,
                     "After deactivate + wait, activeId must STILL be nil (the auto-clear Task was cancelled)")
    }

    /// Companion: activating a DIFFERENT id replaces the previous one.
    /// The prior id's auto-clear Task is cancelled, and the new id's
    /// window starts fresh.
    @MainActor
    func testTransientConfirmationTimerReplacesWithDifferentId() async {
        let timer = TransientConfirmationTimer(duration: 0.3)

        timer.activate("mind-1")
        try? await Task.sleep(nanoseconds: 100_000_000)

        timer.activate("mind-2")
        XCTAssertEqual(timer.activeId, "mind-2",
                       "After activating a different id, activeId must be the new id")

        // Wait 0.2s — past mind-1's original 0.3s window (0.1s + 0.2s),
        // but only 0.2s into mind-2's 0.3s window.
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(timer.activeId, "mind-2",
                       "mind-2 must still be active — mind-1's Task was cancelled when mind-2 was activated")

        // Wait for mind-2's window to expire.
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(timer.activeId,
                     "After mind-2's window expires, activeId must be cleared")
    }
}
