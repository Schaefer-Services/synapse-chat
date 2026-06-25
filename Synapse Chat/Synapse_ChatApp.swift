//
//  Synapse_ChatApp.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//

import SwiftUI

@main
struct Synapse_ChatApp: App {

    @StateObject private var auth = AuthManager.shared
    @StateObject private var settings = SettingsViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(auth)
                .environmentObject(settings)
                .preferredColorScheme(settings.theme.colorScheme)
                .task {
                    await auth.restoreSession()
                }
        }
    }
}
