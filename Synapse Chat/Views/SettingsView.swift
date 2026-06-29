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
//  Review fixes (Settings & Memory review):
//    S.1  The "Save Mind Key" button now also records the absence of
//         an active Mind ID via `ActiveMindStore.setActive(nil)`,
//         because the user pasted a raw key (rather than activating
//         a known Mind from the in-app Mind Manager). This keeps
//         `deleteMind` from incorrectly clearing a manually-entered
//         key whose source Mind ID is unknown.
//    S.2  The "Clear Mind Key" button likewise clears the stored
//         active Mind ID, so a subsequent Mind deletion can't match
//         a stale ID and wrongly clear the freshly-pasted key.
//    S.3  Replaced the deprecated `.autocapitalization(.none)` with
//         `.textInputAutocapitalization(.never)` (the iOS 15+ successor).
//    S.4  Added accessibility labels and hints to the Mind Key
//         section's NavigationLinks and the SecureField, and made
//         the "Browse Memories" link announce its disabled state
//         explicitly via an accessibility hint.
//
//  Review fixes (round 2):
//    S.5  Removed two dead `@State` properties — `isShowingMemoryBrowser`
//         and `showMindKeySection` — that were declared but never
//         read or written anywhere in the view. Dead state is a
//         maintenance hazard: a future reader might think they drive
//         real behaviour, and SwiftUI spends cycles diffing them on
//         every body re-evaluation. The Memory Browser is opened
//         via a `NavigationLink` (no presentation flag needed) and
//         the Mind Key section is always visible (no toggle).
//

import SwiftUI

struct SettingsView: View {

    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var settings: SettingsViewModel
    @EnvironmentObject private var pushManager: PushManager

    // S.5: `isShowingMemoryBrowser` and `showMindKeySection` removed —
    // they were never read or written. The Memory Browser is pushed
    // via a NavigationLink (no presentation flag needed), and the
    // Mind Key section is always visible (no toggle).
    @State private var mindKeyInput: String = ""
    @State private var hasMindKey: Bool = false

    // The View previously held its own `SynapseAPI.shared` reference
    // to call `setMindKey` / `hasMindKey` directly. Per the MVVM
    // contract documented in `documentation/architecture.md`, Views
    // must not touch the service layer — Mind-Key persistence is now
    // routed through `SettingsViewModel` (see `setMindKey(_:)` and
    // `hasMindKey` there).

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
                    .accessibilityElement(children: .combine)
                    HStack {
                        Text("settings.display_name")
                        Spacer()
                        Text(auth.currentUser?.displayName ?? "—")
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .accessibilityElement(children: .combine)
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
                                .accessibilityHidden(true)
                            Text(LocalizedStringKey("settings.manage_minds"))
                        }
                    }
                    .accessibilityLabel(NSLocalizedString("settings.manage_minds", comment: ""))
                    .accessibilityHint(NSLocalizedString("settings.accessibility.manage_minds_hint", comment: ""))
                    if hasMindKey {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .accessibilityHidden(true)
                            Text(LocalizedStringKey("settings.mind_key_configured"))
                                .font(.callout)
                            Spacer()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(NSLocalizedString("settings.mind_key_configured", comment: ""))
                        Button(role: .destructive) {
                            // S.2: Clearing the Mind Key must also clear
                            // the stored active Mind ID — otherwise a
                            // later Mind deletion could match the stale
                            // ID and silently clear a freshly-pasted
                            // replacement key.
                            settings.setMindKey("")
                            ActiveMindStore.setActive(nil)
                            hasMindKey = false
                            mindKeyInput = ""
                        } label: {
                            Text(LocalizedStringKey("settings.clear_mind_key"))
                                .frame(minHeight: 36)
                        }
                        .accessibilityLabel(NSLocalizedString("settings.clear_mind_key", comment: ""))
                        .accessibilityHint(NSLocalizedString("settings.accessibility.clear_mind_key_hint", comment: ""))
                    } else {
                        SecureField(LocalizedStringKey("settings.enter_mind_key"), text: $mindKeyInput)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .disableAutocorrection(true)
                            .accessibilityLabel(NSLocalizedString("settings.mind_key", comment: ""))
                            .accessibilityHint(NSLocalizedString("settings.accessibility.mind_key_hint", comment: ""))
                        Button(LocalizedStringKey("settings.save_mind_key")) {
                            let trimmed = mindKeyInput.trimmingCharacters(in: .whitespaces)
                            guard !trimmed.isEmpty else { return }
                            settings.setMindKey(trimmed)
                            // S.1: The user pasted a raw Mind Key
                            // without going through the in-app Mind
                            // Manager, so we don't know which Mind it
                            // belongs to. Clear the stored active Mind
                            // ID so `deleteMind` doesn't match a stale
                            // ID and wrongly clear this manually-entered
                            // key.
                            ActiveMindStore.setActive(nil)
                            hasMindKey = true
                            mindKeyInput = ""
                        }
                        .disabled(mindKeyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel(NSLocalizedString("settings.save_mind_key", comment: ""))
                        .accessibilityHint(NSLocalizedString("settings.accessibility.save_mind_key_hint", comment: ""))
                    }
                    // Memory browser link
                    NavigationLink {
                        MemoryBrowserView()
                            .environmentObject(auth)
                    } label: {
                        HStack {
                            Image(systemName: "brain")
                                .accessibilityHidden(true)
                            Text(LocalizedStringKey("settings.browse_memories"))
                        }
                    }
                    .disabled(!hasMindKey)
                    .accessibilityLabel(NSLocalizedString("settings.browse_memories", comment: ""))
                    .accessibilityHint(hasMindKey
                        ? NSLocalizedString("settings.accessibility.browse_memories_hint", comment: "")
                        : NSLocalizedString("settings.accessibility.browse_memories_disabled_hint", comment: ""))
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
                    .accessibilityHint(NSLocalizedString("settings.accessibility.language_hint", comment: ""))
                }

                // MARK: - Notifications
                Section(
                    header: Text("settings.notifications"),
                    footer: Text("settings.push_desc")
                ) {
                    Toggle(LocalizedStringKey("settings.enable_push"), isOn: $settings.pushEnabled)
                        .accessibilityIdentifier("settings.push")
                        .accessibilityHint(NSLocalizedString("settings.accessibility.push_hint", comment: ""))
                        // Bug J1.3: When the user enables push in Settings
                        // (after having it off), request the system
                        // permission and register for remote notifications
                        // immediately — previously the toggle persisted
                        // the choice but no prompt appeared until the next
                        // app launch, leaving the user confused about why
                        // "push is on" but no notifications arrive. We
                        // gate on `auth.isAuthenticated` because there's
                        // no point subscribing a logged-out device.
                        //
                        // Bug J14.1: When the user DISABLES push, we must
                        // actually unsubscribe from the Synapse push
                        // gateway AND unregister from APNS — previously
                        // the toggle only persisted the preference but the
                        // device stayed subscribed, so the user kept
                        // receiving notifications despite the toggle being
                        // off. `PushManager.disablePush()` encapsulates
                        // both operations.
                        .compatibleOnChange(of: settings.pushEnabled) {
                            if settings.pushEnabled && auth.isAuthenticated {
                                Task { @MainActor in
                                    await pushManager.requestPermission()
                                    if pushManager.isAuthorized {
                                        pushManager.registerForRemoteNotifications()
                                    }
                                }
                            } else if !settings.pushEnabled {
                                // Bug J14.1: Actually turn off push —
                                // unsubscribe from Synapse and unregister
                                // from APNS so notifications stop arriving.
                                // Safe to call even if push was never
                                // registered (no-op when no device token).
                                Task { @MainActor in
                                    await pushManager.disablePush()
                                }
                            }
                        }
                }

                // MARK: - About
                Section(header: Text("settings.about")) {
                    HStack {
                        Text("common.version")
                        Spacer()
                        Text(appVersion)
                            .foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    if let url = URL(string: "https://synapse.schaefer.zone") {
                        Link(destination: url) {
                            HStack {
                                Image(systemName: "globe")
                                    .accessibilityHidden(true)
                                Text("settings.website")
                                Spacer()
                                Image(systemName: "arrow.up.right.square")
                                    .foregroundColor(.secondary)
                                    .font(.caption)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel(NSLocalizedString("settings.website", comment: ""))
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
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("settings.logout")
                    .disabled(!auth.isAuthenticated)
                    .accessibilityHint(NSLocalizedString("settings.accessibility.sign_out_hint", comment: ""))
                }
            }
            .navigationTitle(LocalizedStringKey("settings.title"))
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
        .onAppear {
            hasMindKey = settings.hasMindKey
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
            .environmentObject(PushManager.shared)
    }
}
#endif
