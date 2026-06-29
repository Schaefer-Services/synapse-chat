//
//  PushManager.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Manages remote (push) notifications for Synapse Chat.
//
//  Synapse exposes a Web Push subscription API (`POST /push/subscribe`
//  with `{endpoint, keys_p256dh, keys_auth}`). On iOS we cannot speak
//  Web Push directly — instead we send the native APNS device token as
//  an `apns://<hex>` endpoint with empty keys. The Synapse push gateway
//  recognises the `apns://` scheme and routes the notification through
//  APNS instead of Web Push.
//
//  Notification category (Bug B.1):
//  -------------------------------
//  Registers a `SYNAPSE_CHAT_CATEGORY` with a `UNTextInputNotificationAction`
//  so the user can reply inline from the lock screen / notification banner
//  without opening the app. The typed text is sent via
//  `SynapseAPI.sendMessage(content:replyToId:)`. The `reply_to_id` is
//  read from the notification's `userInfo["message_id"]` if present,
//  enabling threaded replies.
//
//  Tap-to-open (Bug B.3):
//  ----------------------
//  A default notification tap (not the reply action) posts a
//  `.synapsePushTapped` `Notification` that `ChatView` observes to
//  refresh the chat history and scroll to the newest message.
//
//  macOS does not support `UIApplication.registerForRemoteNotifications`;
//  on macOS the manager degrades to permission requests only and never
//  subscribes to a remote APNS endpoint.
//
//  Concurrency
//  -----------
//  `@MainActor`-isolated because it owns published UI state. The
//  `init` is MainActor-isolated too — callers (the App's
//  `@StateObject` and `@MainActor`-annotated tests) are already on
//  MainActor. Setting `notificationCenter.delegate = self` from
//  `init` is therefore safe.
//
//  Security review hardening
//  -------------------------
//  - `deviceToken` is no longer `@Published`. The raw APNS hex token is
//    sensitive (anyone holding it can push to the device), so it
//    should not be observable by arbitrary SwiftUI views. It's still
//    `private(set)` readable for tests and for `unsubscribeFromSynapse`,
//    but it does NOT appear in `objectWillChange` emissions. UIs that
//    need to know whether push is active observe `isPushRegistered`
//    instead.
//  - `lastAPNsError` and `lastSubscriptionError` are published so the
//    UI can surface APNS / subscription failures to the user instead
//    of silently swallowing them.
//  - `setDeviceToken(_:)` guards against empty `Data` so we never
//    register an `apns://` (no-token) endpoint with the server.
//  - The auto-subscribe `Task` spawned by `setDeviceToken` captures
//    `self` weakly so test instances of `PushManager` are deallocated
//    promptly.
//  - `PushManager` observes `.synapseUserLoggedOut` and unsubscribes
//    the device from the Synapse push gateway on logout, so the user
//    stops receiving notifications for the account they just logged
//    out of.
//  - `registerForRemoteNotifications()` schedules a watchdog that
//    surfaces a `lastAPNsError` if no token is delivered within a
//    configurable timeout (default 10s). This makes a stuck APNS
//    registration visible instead of leaving the user with no push
//    and no explanation.
//

import Foundation
import UserNotifications
import Combine

#if os(iOS)
import UIKit
#endif

/// Notification names posted by `PushManager` for app-level observers.
extension Notification.Name {
    /// Posted when the user taps a push notification (not the inline
    /// reply action). `ChatView` observes this to refresh the chat
    /// history and scroll to the newest message.
    static let synapsePushTapped = Notification.Name("synapse.push.tapped")
}

/// Category + action identifiers for push notifications.
enum PushNotificationConfig {
    /// The notification category registered with `UNUserNotificationCenter`.
    /// The server must include `"category": "SYNAPSE_CHAT_CATEGORY"` in the
    /// APNS payload `aps` dictionary for the inline-reply action to appear.
    static let categoryIdentifier = "SYNAPSE_CHAT_CATEGORY"
    /// The inline-reply action identifier.
    static let replyActionIdentifier = "SYNAPSE_REPLY_ACTION"
    /// The default tap action identifier (system-provided).
    static let defaultActionIdentifier = UNNotificationDefaultActionIdentifier
}

@MainActor
final class PushManager: NSObject, ObservableObject {

    static let shared = PushManager()

    // MARK: - Published state
    //
    // SECURITY: `deviceToken` is intentionally NOT `@Published`. The raw
    // APNS hex token is sensitive (anyone holding it can push arbitrary
    // notifications to the device), so it must not be observable by
    // arbitrary SwiftUI views. UIs that need to know whether push is
    // active observe `isPushRegistered` instead. `deviceToken` is still
    // `private(set)`-readable for tests and for `unsubscribeFromSynapse`,
    // but it does not appear in `objectWillChange` emissions.

    @Published private(set) var isAuthorized: Bool = false
    /// True after a device token has been received AND successfully
    /// subscribed to the Synapse push gateway. Bind this from the UI
    /// to show "push is on" / "push is off".
    @Published private(set) var isPushRegistered: Bool = false
    /// Last error from APNS token registration (e.g. missing entitlement,
    /// simulator not supported). `nil` when no error has occurred or
    /// after a successful registration. Surfaced to the UI so the user
    /// can act on it instead of being mystified by missing push.
    @Published private(set) var lastAPNsError: String?
    /// Last error from `subscribeToSynapse(token:)` (e.g. network
    /// failure, server 5xx). `nil` when no error has occurred or after
    /// a successful subscription. Surfaced to the UI so the user can
    /// tap "retry" instead of being silently unsubscribed.
    @Published private(set) var lastSubscriptionError: String?

    /// The raw APNS device token as a hex string. Sensitive — must
    /// not be displayed in the UI. `private(set)` so tests and
    /// `unsubscribeFromSynapse` can read it, but external code
    /// cannot mutate it.
    private(set) var deviceToken: String?

    // MARK: - Dependencies

    private let api: SynapseAPI
    private let notificationCenter: UNUserNotificationCenter

    /// How long to wait for APNS to deliver a token before surfacing
    /// a timeout error on `lastAPNsError`. Defaults to 10s for
    /// production; tests can pass a smaller value.
    private let apnsTimeout: TimeInterval

    /// Watchdog task that fires `lastAPNsError` if no token is
    /// delivered within `apnsTimeout`. Cancelled by `setDeviceToken`.
    ///
    /// Marked `nonisolated(unsafe)` so it can be cancelled from
    /// `deinit` (which is nonisolated on a `@MainActor` class). This
    /// is safe because every other access (in `init`,
    /// `registerForRemoteNotifications`, `setDeviceToken`) happens on
    /// the MainActor, and `deinit` only runs when no other reference
    /// to this instance exists — so there's no concurrent access.
    nonisolated(unsafe) private var apnsWatchdog: Task<Void, Never>?

    /// Token for the `.synapseUserLoggedOut` observer. Stored so we
    /// can remove it in `deinit` (important for test instances that
    /// are short-lived — without this they'd leak via NotificationCenter's
    /// strong reference).
    ///
    /// Same `nonisolated(unsafe)` rationale as `apnsWatchdog`: written
    /// once in `init` (on MainActor), read once in `deinit` (nonisolated).
    nonisolated(unsafe) private var logoutObserver: NSObjectProtocol?

    // MARK: - Designated init (used by `.shared` and by tests)

    init(
        api: SynapseAPI = SynapseAPI(),
        notificationCenter: UNUserNotificationCenter = .current(),
        apnsTimeout: TimeInterval = 10
    ) {
        self.api = api
        self.notificationCenter = notificationCenter
        self.apnsTimeout = apnsTimeout
        super.init()
        // Wire ourselves as the delegate so foreground presentation and
        // tap handling can be customised.
        self.notificationCenter.delegate = self
        // Register the notification category with the inline-reply action.
        // This MUST be called at launch (not lazily) so the category is
        // available before the first notification arrives.
        self.registerNotificationCategory()
        // Observe logout so we can unsubscribe the device token from the
        // Synapse push gateway. `queue: .main` ensures the handler runs
        // on MainActor (where `PushManager` is isolated).
        self.logoutObserver = NotificationCenter.default.addObserver(
            forName: .synapseUserLoggedOut,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.handleUserLoggedOut()
            }
        }
    }

    nonisolated deinit {
        // `NotificationCenter.default.removeObserver` is thread-safe;
        // safe to call from non-isolated `deinit` of a `@MainActor`
        // class.
        if let observer = logoutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        apnsWatchdog?.cancel()
    }

    // MARK: - Notification category registration (Bug B.1)

    /// Registers the `SYNAPSE_CHAT_CATEGORY` notification category with
    /// a `UNTextInputNotificationAction` for inline reply.
    ///
    /// This is called once in `init`. Calling it multiple times is safe —
    /// `setNotificationCategories` replaces all previously registered
    /// categories.
    private func registerNotificationCategory() {
        let replyAction = UNTextInputNotificationAction(
            identifier: PushNotificationConfig.replyActionIdentifier,
            title: NSLocalizedString("chat.reply", comment: ""),
            options: [.foreground],
            textInputButtonTitle: NSLocalizedString("chat.send", comment: ""),
            textInputPlaceholder: NSLocalizedString("push.reply_placeholder", comment: "")
        )

        let category = UNNotificationCategory(
            identifier: PushNotificationConfig.categoryIdentifier,
            actions: [replyAction],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )

        notificationCenter.setNotificationCategories([category])
    }

    // MARK: - Permission

    /// Asks the user for authorization to display alerts, play sounds,
    /// and update the badge. Updates `isAuthorized` on completion.
    func requestPermission() async {
        let options: UNAuthorizationOptions = [.alert, .badge, .sound]
        do {
            let granted = try await notificationCenter.requestAuthorization(options: options)
            isAuthorized = granted
        } catch {
            isAuthorized = false
        }
    }

    /// Refreshes `isAuthorized` from the system without prompting.
    func refreshAuthorizationStatus() async {
        let settings = await notificationCenter.notificationSettings()
        isAuthorized = settings.authorizationStatus == .authorized
    }

    // MARK: - APNS token registration (iOS only)

    #if os(iOS)
    /// Triggers APNS token registration. The system delivers the token
    /// asynchronously via `UIApplicationDelegate.application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`,
    /// which the app forwards to `setDeviceToken(_:)`.
    ///
    /// Also schedules a watchdog: if no token is delivered within
    /// `apnsTimeout` seconds, `lastAPNsError` is populated with a
    /// timeout message so the user isn't left wondering why push
    /// doesn't work.
    func registerForRemoteNotifications() {
        // Cancel any prior watchdog (e.g. the user toggled push off
        // and back on) before scheduling a fresh one.
        apnsWatchdog?.cancel()
        let timeout = apnsTimeout
        apnsWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard let self = self else { return }
            // If a token arrived in the meantime, `setDeviceToken`
            // will already have cancelled this Task — but double-check
            // `deviceToken` defensively.
            if self.deviceToken == nil {
                self.lastAPNsError = NSLocalizedString(
                    "push.apns.timeout",
                    comment: "Shown when APNS hasn't delivered a token in time"
                )
            }
        }
        DispatchQueue.main.async {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }
    #else
    /// No-op on macOS — remote notifications via `UIApplication` are not
    /// available. Provided so call-sites compile cross-platform.
    func registerForRemoteNotifications() {
        // No-op.
    }
    #endif

    /// Called by the app delegate (or by tests) when APNS hands back a
    /// device token. Converts the opaque `Data` blob to a hex string and
    /// stores it on `deviceToken`, then auto-subscribes to Synapse push.
    ///
    /// Empty `Data` is rejected — an empty token would produce an
    /// `apns://` endpoint string that the server would either reject
    /// or, worse, store as a "subscribe to nothing" entry that
    /// silently swallows future notifications. Either way, surfacing
    /// it as an error is safer than silently sending garbage.
    ///
    /// **Review v2 — duplicate-token skip:** APNS re-delivers the same
    /// device token on every app launch, every device unlock, and on
    /// various other system events. The previous implementation
    /// unconditionally kicked off a `subscribeToSynapse` network
    /// request for every delivery, generating steady server load and
    /// cellular traffic for zero benefit (the server already has the
    /// subscription). We now skip the re-subscribe when the token is
    /// unchanged AND `isPushRegistered` is already `true` — a prior
    /// failed subscribe (`isPushRegistered == false`) still retries on
    /// the next delivery so transient errors self-heal.
    func setDeviceToken(_ token: Data) {
        // The watchdog succeeded — cancel the timeout.
        apnsWatchdog?.cancel()
        apnsWatchdog = nil
        // Clear any prior APNS error — we got a token.
        lastAPNsError = nil

        guard !token.isEmpty else {
            lastAPNsError = NSLocalizedString(
                "push.apns.empty_token",
                comment: "Shown when APNS delivers an empty token"
            )
            #if DEBUG
            print("[PushManager] setDeviceToken called with empty Data — ignoring")
            #endif
            return
        }

        let hex = token.map { String(format: "%02x", $0) }.joined()

        // Review v2 (Fix 2): skip the re-subscribe when APNS re-delivers
        // the same token AND we're already subscribed. We deliberately
        // do NOT skip when `isPushRegistered` is false — a prior failed
        // subscribe should be retried on the next token delivery.
        if deviceToken == hex && isPushRegistered {
            return
        }

        deviceToken = hex
        // Auto-subscribe now that we have the token (Bug B.2 fix).
        // `[weak self]` so test instances of `PushManager` are
        // deallocated promptly.
        //
        // Review v2 (Fix 3): the Task is `@MainActor`-isolated so the
        // post-subscribe rollback check can touch MainActor state
        // directly. `autoSubscribe(token:)` re-checks `deviceToken`
        // after the subscribe completes; if logout cleared it while
        // the subscribe was in flight, the rollback flips
        // `isPushRegistered` back to `false` and defensively
        // unsubscribes — see `autoSubscribe(token:)` for the rationale.
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            await self.autoSubscribe(token: hex)
        }
    }

    /// Subscribes to the Synapse push gateway, then rolls back if the
    /// device token was cleared (by `handleUserLoggedOut`) while the
    /// subscribe network call was in flight.
    ///
    /// **Review v2 — subscribe/logout race (Fix 3):** Before this fix,
    /// a subscribe that completed AFTER logout would unconditionally
    /// flip `isPushRegistered` back to `true`, leaving the UI showing
    /// "push is on" for a logged-out user AND leaving a stale
    /// subscription on the server (so the device kept receiving push
    /// notifications for the account the user had just logged out of).
    ///
    /// The race window is small but real: `setDeviceToken` kicks off
    /// `subscribeToSynapse` (one network round-trip); if the user
    /// logs out before that round-trip completes, `handleUserLoggedOut`
    /// runs concurrently and clears `deviceToken` + unsubscribes. When
    /// the subscribe round-trip then completes, its `isPushRegistered
    /// = true` clobbers the logout's `isPushRegistered = false`.
    ///
    /// The fix re-checks `deviceToken` AFTER the subscribe await
    /// completes. If logout cleared it, we:
    ///   1. Reset `isPushRegistered = false` (undoing the subscribe's
    ///      optimistic `= true`).
    ///   2. Send a defensive `unsubscribePush` so the server doesn't
    ///      keep the stale subscription we just created. This is
    ///      idempotent — if `handleUserLoggedOut`'s own unsubscribe
    ///      already removed it, this second call is a harmless no-op.
    ///
    /// This method is `internal` (not `private`) so the rollback path
    /// can be exercised directly by unit tests without relying on
    /// timing-sensitive race reproduction. The race itself is
    /// inherently non-deterministic; the rollback logic is what makes
    /// it correct, and that logic is what the tests cover.
    func autoSubscribe(token: String) async {
        await subscribeToSynapse(token: token)
        // Re-check after the await — logout may have cleared
        // `deviceToken` while we were waiting for the server. Both
        // this access and the `isPushRegistered` write happen on
        // MainActor (this method is MainActor-isolated), so they
        // cannot race with `handleUserLoggedOut`.
        guard deviceToken != nil else {
            isPushRegistered = false
            // Defensive cleanup: the subscribe we just sent created a
            // server-side subscription for a now-logged-out device.
            // Remove it. `try?` because the subscription may already
            // have been removed by `handleUserLoggedOut`'s own
            // unsubscribe call — a 404 here is expected and harmless.
            try? await api.unsubscribePush(endpoint: "apns://\(token)")
            return
        }
    }

    /// Called by the app delegate when APNS registration fails.
    /// Surfaces the error on `lastAPNsError` so the UI can show it.
    func setAPNsRegistrationError(_ error: Error) {
        apnsWatchdog?.cancel()
        apnsWatchdog = nil
        lastAPNsError = error.localizedDescription
        #if DEBUG
        print("[PushManager] APNS registration failed: \(error.localizedDescription)")
        #endif
    }

    // MARK: - Synapse subscription

    /// Subscribes the current device to Synapse push notifications.
    /// The `token` parameter is the hex APNS token returned by
    /// `setDeviceToken(_:)` (or any string the caller wants to use).
    ///
    /// On iOS the endpoint is `apns://<token>` with empty Web Push keys.
    ///
    /// On success, `isPushRegistered` flips to `true` and
    /// `lastSubscriptionError` is cleared. On failure,
    /// `lastSubscriptionError` is populated so the UI can offer a
    /// retry button. Errors are NOT silently swallowed.
    func subscribeToSynapse(token: String) async {
        let endpoint = "apns://\(token)"
        do {
            try await api.subscribePush(endpoint: endpoint, keysWithAuth: (p256dh: "", auth: ""))
            isPushRegistered = true
            lastSubscriptionError = nil
        } catch {
            isPushRegistered = false
            lastSubscriptionError = error.localizedDescription
            #if DEBUG
            print("[PushManager] subscribe failed: \(error.localizedDescription)")
            #endif
        }
    }

    /// Removes the current device from Synapse's push registry.
    /// On success, `isPushRegistered` flips to `false`.
    func unsubscribeFromSynapse(token: String) async {
        let endpoint = "apns://\(token)"
        do {
            try await api.unsubscribePush(endpoint: endpoint)
            isPushRegistered = false
            // We deliberately DON'T clear `deviceToken` here — the
            // APNS token is still valid and could be re-subscribed
            // (e.g. user logs back in). It's only cleared on a full
            // reset via `handleUserLoggedOut`.
        } catch {
            // Unsubscribe failures are not user-actionable — the
            // server may already have removed the subscription, or
            // the network is down. Log in DEBUG but don't surface.
            #if DEBUG
            print("[PushManager] unsubscribe failed: \(error.localizedDescription)")
            #endif
        }
    }

    /// Disables push notifications for this device. Unsubscribes from
    /// the Synapse push gateway AND unregisters from APNS so the user
    /// stops receiving notifications entirely. Safe to call when push
    /// is not currently registered (no-op).
    ///
    /// Bug J14.1: Previously, toggling push OFF in Settings only
    /// persisted the `pushEnabled` preference but the device stayed
    /// subscribed to both APNS and the Synapse push gateway. The user
    /// kept receiving notifications despite the toggle being off — the
    /// ONLY way to actually stop them was to uninstall the app or log
    /// out. This method provides the missing "actually turn off push"
    /// behaviour, called from `SettingsView` when the toggle flips to
    /// OFF.
    ///
    /// We deliberately do NOT clear `deviceToken` here — the APNS
    /// token is still valid and can be reused if the user re-enables
    /// push. `unregisterForRemoteNotifications` stops the system from
    /// delivering notifications; a subsequent
    /// `registerForRemoteNotifications` (when the user re-enables)
    /// re-arms delivery, usually re-delivering the same token.
    ///
    /// Marked `internal` (not `private`) so `@testable import` tests
    /// can verify the unsubscribe + unregister behaviour without
    /// relying on the SwiftUI toggle.
    func disablePush() async {
        if let token = deviceToken {
            await unsubscribeFromSynapse(token: token)
        }
        #if os(iOS)
        DispatchQueue.main.async {
            UIApplication.shared.unregisterForRemoteNotifications()
        }
        #endif
        // `unsubscribeFromSynapse` already set isPushRegistered = false,
        // but set it here too for the case where deviceToken was nil
        // (e.g. APNS never delivered a token) — the toggle should
        // still reflect "push is off" regardless.
        isPushRegistered = false
    }

    // MARK: - Logout handling

    /// Called when `.synapseUserLoggedOut` is observed. Unsubscribes
    /// the current device token from the Synapse push gateway so the
    /// user stops receiving notifications for the account they just
    /// logged out of.
    ///
    /// Note: the server's `/logout` endpoint SHOULD also invalidate
    /// the subscription server-side, but we do this client-side as
    /// defence in depth — if the server call failed (e.g. offline),
    /// the device-side unsubscribe still happens on the next
    /// successful network call to `/push/unsubscribe`.
    private func handleUserLoggedOut() async {
        guard let token = deviceToken else { return }
        await unsubscribeFromSynapse(token: token)
        // Clear the device token so we don't keep a stale token
        // around. The next `setDeviceToken` (after the user logs
        // back in) will repopulate it.
        deviceToken = nil
        isPushRegistered = false
    }

    // MARK: - Inline reply handling (Bug B.1)

    /// Handles an inline reply from a push notification. Extracts the
    /// typed text, sends it via the Synapse API, and shows a local
    /// "Sending…" notification while the request is in flight.
    ///
    /// - Parameters:
    ///   - text: The user-typed reply text.
    ///   - messageId: The message ID to reply to (from `userInfo["message_id"]`),
    ///     or `nil` for a standalone message.
    ///
    /// **Bug J12.1:** After a successful inline reply, posts
    /// `.synapsePushTapped` so the foreground chat refreshes
    /// immediately. Without this, the user who replied via the lock
    /// screen / notification banner would see their message only on
    /// the next 3-second poll tick — giving the impression the reply
    /// didn't land.
    func handleInlineReply(text: String, replyToMessageId: Int?) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Send the reply via the API. The API call is nonisolated on
        // SynapseAPI, so we can await it from this @MainActor context.
        do {
            _ = try await api.sendMessage(content: trimmed, replyToId: replyToMessageId)
            // Bug J12.1: Refresh the foreground chat so the user sees
            // their reply immediately. `ChatView` observes this
            // notification via `.onReceive(... .synapsePushTapped)`
            // and calls `loadHistory()`. If the app is in the
            // background, the observer is still wired but ChatView
            // isn't rendering — the next foreground transition
            // already triggers a poll via `setForegrounded(true)`,
            // so this is a no-op in that case (no harm done).
            NotificationCenter.default.post(name: .synapsePushTapped, object: nil)
        } catch {
            #if DEBUG
            print("[PushManager] inline reply send failed: \(error.localizedDescription)")
            #endif
            // Show a local error notification so the user knows the
            // reply didn't go through.
            await showLocalNotification(
                title: NSLocalizedString("push.reply_failed_title", comment: ""),
                body: NSLocalizedString("push.reply_failed_body", comment: ""),
                categoryId: nil
            )
        }
    }

    // MARK: - Local notification helper

    /// Shows a local notification (used for inline-reply status feedback).
    /// Safe to call from any MainActor context.
    private func showLocalNotification(title: String, body: String, categoryId: String?) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let categoryId = categoryId {
            content.categoryIdentifier = categoryId
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: trigger
        )
        do {
            try await notificationCenter.add(request)
        } catch {
            #if DEBUG
            print("[PushManager] local notification failed: \(error.localizedDescription)")
            #endif
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension PushManager: UNUserNotificationCenterDelegate {

    /// Foreground presentation: show banner, play sound, update badge.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .badge, .sound])
    }

    /// Tap + inline-reply handler (Bug B.1 + B.3).
    ///
    /// - If the user tapped the "Reply" text-input action, extracts the
    ///   typed text and sends it via `handleInlineReply`.
    /// - If the user tapped the notification body (default action), posts
    ///   a `.synapsePushTapped` notification so `ChatView` can refresh.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo

        if response.actionIdentifier == PushNotificationConfig.replyActionIdentifier {
            // Inline reply — extract the typed text and send it.
            if let textResponse = response as? UNTextInputNotificationResponse {
                let typedText = textResponse.userText
                handleNotificationAction(
                    actionIdentifier: PushNotificationConfig.replyActionIdentifier,
                    userInfo: userInfo,
                    typedText: typedText,
                    completionHandler: completionHandler
                )
                return
            }
        }

        handleNotificationAction(
            actionIdentifier: response.actionIdentifier,
            userInfo: userInfo,
            typedText: nil,
            completionHandler: completionHandler
        )
    }

    /// Testable handler for notification actions. Extracted from
    /// `didReceive` so unit tests can call it without constructing a
    /// `UNNotificationResponse` (which has no public initializer).
    ///
    /// - If the action is the reply action and `typedText` is non-empty,
    ///   sends the reply via `handleInlineReply`.
    /// - If the action is the default tap, posts `.synapsePushTapped`.
    /// - Always calls `completionHandler` when done (possibly async for
    ///   the reply path).
    func handleNotificationAction(
        actionIdentifier: String,
        userInfo: [AnyHashable: Any],
        typedText: String?,
        completionHandler: @escaping () -> Void
    ) {
        if actionIdentifier == PushNotificationConfig.replyActionIdentifier {
            let text = typedText ?? ""
            let messageId = userInfo["message_id"] as? Int
            Task {
                await self.handleInlineReply(text: text, replyToMessageId: messageId)
                completionHandler()
            }
            return
        }

        if actionIdentifier == UNNotificationDefaultActionIdentifier {
            // Default tap — post a notification for ChatView to observe.
            NotificationCenter.default.post(name: .synapsePushTapped, object: nil)
        }

        completionHandler()
    }
}
