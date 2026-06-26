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
