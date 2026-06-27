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

    @Published private(set) var isAuthorized: Bool = false
    @Published private(set) var deviceToken: String?

    // MARK: - Dependencies

    private let api: SynapseAPI
    private let notificationCenter: UNUserNotificationCenter

    init(
        api: SynapseAPI = SynapseAPI(),
        notificationCenter: UNUserNotificationCenter = .current()
    ) {
        self.api = api
        self.notificationCenter = notificationCenter
        super.init()
        // Wire ourselves as the delegate so foreground presentation and
        // tap handling can be customised.
        self.notificationCenter.delegate = self
        // Register the notification category with the inline-reply action.
        // This MUST be called at launch (not lazily) so the category is
        // available before the first notification arrives.
        self.registerNotificationCategory()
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
    func registerForRemoteNotifications() {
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
    func setDeviceToken(_ token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        deviceToken = hex
        // Auto-subscribe now that we have the token (Bug B.2 fix).
        Task {
            await subscribeToSynapse(token: hex)
        }
    }

    // MARK: - Synapse subscription

    /// Subscribes the current device to Synapse push notifications.
    /// The `token` parameter is the hex APNS token returned by
    /// `setDeviceToken(_:)` (or any string the caller wants to use).
    ///
    /// On iOS the endpoint is `apns://<token>` with empty Web Push keys.
    func subscribeToSynapse(token: String) async {
        let endpoint = "apns://\(token)"
        do {
            try await api.subscribePush(endpoint: endpoint, keysWithAuth: (p256dh: "", auth: ""))
        } catch {
            // Surface failures as a published flag if needed in future;
            // for now we silently swallow so the caller doesn't crash.
            #if DEBUG
            print("[PushManager] subscribe failed: \(error.localizedDescription)")
            #endif
        }
    }

    /// Removes the current device from Synapse's push registry.
    func unsubscribeFromSynapse(token: String) async {
        let endpoint = "apns://\(token)"
        do {
            try await api.unsubscribePush(endpoint: endpoint)
        } catch {
            #if DEBUG
            print("[PushManager] unsubscribe failed: \(error.localizedDescription)")
            #endif
        }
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
    func handleInlineReply(text: String, replyToMessageId: Int?) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Send the reply via the API. The API call is nonisolated on
        // SynapseAPI, so we can await it from this @MainActor context.
        do {
            _ = try await api.sendMessage(content: trimmed, replyToId: replyToMessageId)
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
