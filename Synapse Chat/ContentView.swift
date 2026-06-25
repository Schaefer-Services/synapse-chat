//
//  ContentView.swift
//  Synapse Chat
//
//  Root view that routes between Login and the main TabView (Chat + Settings)
//  based on the AuthManager's `isAuthenticated` state. Also applies the
//  user's preferred color scheme (system / light / dark) at the root.
//

import SwiftUI

struct ContentView: View {

    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var settings: SettingsViewModel

    var body: some View {
        Group {
            if auth.isAuthenticated {
                MainTabView()
            } else {
                LoginView()
            }
        }
        .animation(.easeInOut, value: auth.isAuthenticated)
        .preferredColorScheme(settings.theme.colorScheme)
    }
}

// MARK: - MainTabView

/// Two-tab container shown when the user is authenticated:
/// - Chat tab → ChatView
/// - Settings tab → SettingsView
struct MainTabView: View {
    var body: some View {
        TabView {
            ChatView()
                .tabItem {
                    Label("Chat", systemImage: "bubble.left.and.bubble.right")
                }
                .accessibilityIdentifier("tab.chat")

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("tab.settings")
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
    }
}
#endif
