//
//  SynapseAppDelegate.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  UIApplicationDelegate / NSApplicationDelegate adapter for the SwiftUI
//  app lifecycle.
//
//  The SwiftUI `@main` App struct doesn't receive `UIApplicationDelegate`
//  callbacks by default. To get the APNS device token delivery callback
//  (`application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`),
//  we register this adapter via `UIApplicationDelegateAdaptor` (iOS) /
//  `NSApplicationDelegateAdaptor` (macOS) in `Synapse_ChatApp`.
//
//  Bug B.2: Previously, `PushManager.subscribeToSynapse(token:)` existed
//  but was never called. The APNS token arrived via this delegate
//  callback, but no delegate was wired up in the SwiftUI lifecycle, so
//  the push subscription flow was broken end-to-end. This adapter closes
//  the loop: APNS token → `PushManager.setDeviceToken` → auto-subscribe.
//

import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Platform-agnostic app delegate that forwards APNS token delivery
/// to `PushManager`.
///
/// On iOS, conforms to `UIApplicationDelegate`.
/// On macOS, conforms to `NSApplicationDelegate` (APNS delivery is
/// iOS-only, so the macOS methods are no-ops — the class exists solely
/// so the `NSApplicationDelegateAdaptor` compiles).
final class SynapseAppDelegate: NSObject {
    // The PushManager is injected by the SwiftUI environment via the
    // @UIApplicationDelegateAdaptor / @NSApplicationDelegateAdaptor.
    // We access it through the shared singleton to avoid circular
    // dependency issues during init.
}

#if os(iOS)
// MARK: - UIApplicationDelegate (iOS)

extension SynapseAppDelegate: UIApplicationDelegate {

    /// Called by the system when APNS successfully registers the device
    /// and returns a token. Forwards the raw `Data` blob to
    /// `PushManager.setDeviceToken`, which converts it to hex and
    /// auto-subscribes to the Synapse push gateway.
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            await PushManager.shared.refreshAuthorizationStatus()
            PushManager.shared.setDeviceToken(deviceToken)
        }
    }

    /// Called by the system when APNS registration fails. Forwards the error
    /// to `PushManager.setAPNsRegistrationError(_:)` so it can be surfaced on
    /// the `lastAPNsError` published property (instead of being silently
    /// logged in DEBUG and invisible in RELEASE).
    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Task { @MainActor in
            PushManager.shared.setAPNsRegistrationError(error)
        }
    }
}
#elseif os(macOS)
// MARK: - NSApplicationDelegate (macOS)

extension SynapseAppDelegate: NSApplicationDelegate {
    // APNS delivery via `registerForRemoteNotifications` is iOS-only.
    // On macOS the PushManager degrades to permission requests only.
    // No delegate methods to implement.
}
#endif
