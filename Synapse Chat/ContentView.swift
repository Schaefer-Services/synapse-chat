//
//  ContentView.swift
//  Synapse Chat
//
//  Root view that routes between Login and the main ChatView based on the
//  AuthManager's `isAuthenticated` state. Also applies the user's preferred
//  color scheme (system / light / dark) at the root.
//
//  The settings screen is reached via a gear button in the leading slot
//  of the chat's navigation bar (presented as a sheet) rather than as a
//  second tab — this keeps the chat as the single focus of the app and
//  frees up the bottom of the screen for the message input bar.
//

import SwiftUI

struct ContentView: View {

    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var settings: SettingsViewModel
    @EnvironmentObject private var pushManager: PushManager

    var body: some View {
        Group {
            if auth.isAuthenticated {
                ChatView()
            } else {
                LoginView()
            }
        }
        .animation(.easeInOut, value: auth.isAuthenticated)
        .preferredColorScheme(settings.theme.colorScheme)
        // Bug J1.2: First-launch push permission.
        // `Synapse_ChatApp.task` only requests push permission when
        // `auth.isAuthenticated` is ALREADY true at launch (i.e. the
        // session was restored from the Keychain). A first-launch user
        // who logs in via `LoginView` (or registers via
        // `RegisterView`) flips `isAuthenticated` to `true` AFTER the
        // App's `.task` has run — so the system permission prompt
        // never appeared, and push was silently broken until the user
        // force-quit and relaunched the app. Observing the transition
        // here and requesting permission when it flips to `true`
        // (gated by `settings.pushEnabled` so we honour the user's
        // opt-out) closes the gap.
        .compatibleOnChange(of: auth.isAuthenticated) {
            if auth.isAuthenticated && settings.pushEnabled {
                Task { @MainActor in
                    await pushManager.requestPermission()
                    pushManager.registerForRemoteNotifications()
                }
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(AuthManager())
            .environmentObject(SettingsViewModel())
            .environmentObject(PushManager.shared)
    }
}
#endif
