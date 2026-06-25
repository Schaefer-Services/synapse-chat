//
//  SettingsView.swift
//  Synapse Chat
//
//  App-level settings screen.
//
//  - Account section: shows the current user's email + display name
//  - Appearance section: Theme picker (System / Light / Dark)
//  - Language section: Picker with all 20 supported languages
//  - Notifications section: Push notifications toggle
//  - About section: App version + link to the Synapse website
//  - Sign-out button (destructive)
//

import SwiftUI

struct SettingsView: View {

    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var settings: SettingsViewModel

    var body: some View {
        NavigationView {
            Form {

                // MARK: - Account
                Section(header: Text("settings.account")) {
                    HStack {
                        Text("settings.email")
                        Spacer()
                        Text(auth.currentUser?.email ?? "—")
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack {
                        Text("settings.display_name")
                        Spacer()
                        Text(auth.currentUser?.displayName ?? "—")
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                // MARK: - Appearance
                Section(header: Text("settings.theme")) {
                    Picker("Theme", selection: $settings.theme) {
                        ForEach(ThemeMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.theme")
                }

                // MARK: - Language
                Section(header: Text("settings.language")) {
                    Picker("Language", selection: $settings.language) {
                        ForEach(LanguageCatalog.all) { lang in
                            HStack {
                                Text(lang.nativeName)
                                Text(" (\(lang.name))")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .tag(lang.id)
                        }
                    }
                    .accessibilityIdentifier("settings.language")
                }

                // MARK: - Notifications
                Section(
                    header: Text("settings.notifications"),
                    footer: Text("settings.push_desc")
                ) {
                    Toggle("Enable Push Notifications", isOn: $settings.pushEnabled)
                        .accessibilityIdentifier("settings.push")
                }

                // MARK: - About
                Section(header: Text("settings.about")) {
                    HStack {
                        Text("common.version")
                        Spacer()
                        Text(appVersion)
                            .foregroundColor(.secondary)
                    }
                    if let url = URL(string: "https://synapse.schaefer.zone") {
                        Link(destination: url) {
                            HStack {
                                Image(systemName: "globe")
                                Text("settings.website")
                                Spacer()
                                Image(systemName: "arrow.up.right.square")
                                    .foregroundColor(.secondary)
                                    .font(.caption)
                            }
                        }
                        .accessibilityHint("Opens the Synapse website in your browser")
                    }
                }

                // MARK: - Sign out
                Section {
                    Button(role: .destructive) {
                        Task { await auth.logout() }
                    } label: {
                        HStack {
                            Spacer()
                            Text("common.sign_out")
                            Spacer()
                        }
                    }
                    .accessibilityIdentifier("settings.logout")
                    .disabled(!auth.isAuthenticated)
                }
            }
            .navigationTitle("Settings")
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
    }

    // MARK: - Helpers

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

// MARK: - Previews

#if DEBUG
struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
            .environmentObject(AuthManager())
            .environmentObject(SettingsViewModel())
    }
}
#endif
