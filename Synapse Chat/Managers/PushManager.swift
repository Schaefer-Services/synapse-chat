//
//  PushManager.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//

import Foundation
import UserNotifications
import Combine

#if os(iOS)
import UIKit
#endif

/// Manages remote (push) notifications for Synapse Chat.
///
/// Synapse exposes a Web Push subscription API (`POST /push/subscribe`
/// with `{endpoint, keys_p256dh, keys_auth}`). On iOS we cannot speak
/// Web Push directly — instead we send the native APNS device token as
/// an `apns://<hex>` endpoint with empty keys. The Synapse push gateway
/// recognises the `apns://` scheme and routes the notification through
/// APNS instead of Web Push.
///
/// macOS does not support `UIApplication.registerForRemoteNotifications`;
/// on macOS the manager degrades to permission requests only and never
/// subscribes to a remote APNS endpoint.
///
/// Concurrency
/// -----------
/// `@MainActor`-isolated because it owns published UI state. The
/// `init` is MainActor-isolated too — callers (the App's
/// `@StateObject` and `@MainActor`-annotated tests) are already on
/// MainActor. Setting `notificationCenter.delegate = self` from
/// `init` is therefore safe.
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
    /// stores it on `deviceToken`.
    func setDeviceToken(_ token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        deviceToken = hex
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

    /// Tap handler — currently a no-op pass-through, but exposed so
    /// future routing (e.g. open a chat thread) can plug in here.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}
