//
//  Synapse_ChatApp.swift
//  Synapse Chat
//
//  App entry point.
//
//  - Owns the AuthManager and SettingsViewModel as @StateObjects so
//    they survive view re-creation and are injectable via the SwiftUI
//    environment.
//  - No SwiftData / ModelContainer is used — the app talks to the
//    Synapse backend over HTTP via `SynapseAPI`.
//  - On launch, calls `auth.restoreSession()` to silently validate any
//    persisted JWT and route the user to Login or Chat accordingly.
//  - Theme is applied at the root via `settings.theme.colorScheme`.
//  - When launched with `-UITestMockMode` (from UI tests), swaps the
//    global `SynapseAPI.defaultSession` for one backed by
//    `UITestMockURLProtocol` so the whole app runs offline with
//    deterministic canned responses. Optionally auto-authenticates
//    when `-UITestAuthenticated` is also passed.
//

import SwiftUI

@main
struct Synapse_ChatApp: App {

    @StateObject private var auth = AuthManager()
    @StateObject private var settings = SettingsViewModel()
    @StateObject private var pushManager = PushManager()

    #if os(iOS)
    @UIApplicationDelegateAdaptor(SynapseAppDelegate.self) private var appDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(SynapseAppDelegate.self) private var appDelegate
    #endif

    private let isUITestMockMode: Bool = {
        ProcessInfo.processInfo.arguments.contains("-UITestMockMode")
    }()

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestMockMode") {
            // Swap in a mock URLSession so every SynapseAPI instance
            // created downstream returns canned offline responses.
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [UITestMockURLProtocol.self]
            SynapseAPI.defaultSession = URLSession(configuration: config)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(auth)
                .environmentObject(settings)
                .environmentObject(pushManager)
                .preferredColorScheme(settings.theme.colorScheme)
                .task {
                    #if DEBUG
                    if isUITestMockMode,
                       ProcessInfo.processInfo.arguments.contains("-UITestAuthenticated") {
                        // Skip the network round-trip and start at the chat screen.
                        auth.isAuthenticated = true
                        auth.currentUser = UserInfo(
                            id: "ui-test-user",
                            email: "uitest@example.com",
                            display_name: "UI Test User"
                        )
                        // Seed the keychain so subsequent API calls carry a token.
                        KeychainHelper.shared.save(token: "ui-test-jwt-token")
                        return
                    }
                    #endif
                    await auth.restoreSession()
                    // After session restore, request push permission and
                    // register for remote notifications if authenticated.
                    if auth.isAuthenticated && settings.pushEnabled {
                        await pushManager.requestPermission()
                        pushManager.registerForRemoteNotifications()
                    }
                }
        }
    }
}
