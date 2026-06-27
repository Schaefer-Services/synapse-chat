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

    @State private var isShowingMemoryBrowser = false
    @State private var mindKeyInput: String = ""
    @State private var hasMindKey: Bool = false
    @State private var showMindKeySection: Bool = false

    private let api = SynapseAPI.shared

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

                // MARK: - Mind Key (Bug B.5 — Power-User feature)
                Section(
                    header: Text(LocalizedStringKey("settings.mind_key")),
                    footer: Text(LocalizedStringKey("settings.mind_key_footer"))
                ) {
                    // B2.1: Link to Mind Management
                    NavigationLink {
                        MindManagementView()
                            .environmentObject(auth)
                    } label: {
                        HStack {
                            Image(systemName: "brain")
                            Text(LocalizedStringKey("settings.manage_minds"))
                        }
                    }
                    .accessibilityHint(NSLocalizedString("settings.accessibility.manage_minds_hint", comment: ""))
                    if hasMindKey {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(LocalizedStringKey("settings.mind_key_configured"))
                                .font(.callout)
                            Spacer()
                        }
                        Button(role: .destructive) {
                            api.setMindKey("")
                            hasMindKey = false
                            mindKeyInput = ""
                        } label: {
                            Text(LocalizedStringKey("settings.clear_mind_key"))
                        }
                    } else {
                        SecureField(LocalizedStringKey("settings.enter_mind_key"), text: $mindKeyInput)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .accessibilityLabel(NSLocalizedString("settings.mind_key", comment: ""))
                            .accessibilityHint(NSLocalizedString("settings.accessibility.mind_key_hint", comment: ""))
                        Button(LocalizedStringKey("settings.save_mind_key")) {
                            let trimmed = mindKeyInput.trimmingCharacters(in: .whitespaces)
                            guard !trimmed.isEmpty else { return }
                            api.setMindKey(trimmed)
                            hasMindKey = true
                            mindKeyInput = ""
                        }
                        .disabled(mindKeyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    // Memory browser link
                    NavigationLink {
                        MemoryBrowserView()
                            .environmentObject(auth)
                    } label: {
                        HStack {
                            Image(systemName: "brain")
                            Text(LocalizedStringKey("settings.browse_memories"))
                        }
                    }
                    .disabled(!hasMindKey)
                }

                // MARK: - Appearance
                Section(header: Text("settings.theme")) {
                    Picker(LocalizedStringKey("settings.theme_picker"), selection: $settings.theme) {
                        ForEach(ThemeMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.theme")
                }

                // MARK: - Language
                Section(header: Text("settings.language")) {
                    Picker(LocalizedStringKey("settings.language_picker"), selection: $settings.language) {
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
                    Toggle(LocalizedStringKey("settings.enable_push"), isOn: $settings.pushEnabled)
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
                        .accessibilityHint(NSLocalizedString("settings.accessibility.website_hint", comment: ""))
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
            .navigationTitle(LocalizedStringKey("settings.title"))
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
        .onAppear {
            hasMindKey = api.hasMindKey
        }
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
