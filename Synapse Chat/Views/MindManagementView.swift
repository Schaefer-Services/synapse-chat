//
//  MindManagementView.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  Mind management screen (Zyklus B, Bug B2.1).
//
//  The Synapse server allows each user to have multiple Minds (AI "brains").
//  Each Mind has a Mind Key that unlocks the /memory/* endpoints. This
//  screen lets the user:
//    - List all their Minds
//    - Create a new Mind (and copy the Mind Key)
//    - Delete a Mind (irreversible — deletes all its memories)
//    - Set a Mind Key as the active key for the Memory Browser
//
//  Previously, the only way to create a Mind was via the web UI or the
//  API directly. The iOS app required the user to already have a Mind Key,
//  with no way to create one — a critical gap in the power-user journey.
//
//  Review fixes (Settings & Memory review):
//    M.1  Deleting the active Mind now actually clears the active Mind
//         Key. The previous implementation compared `api.mindKey ==
//         mind.mind_key`, but `mind.mind_key` from the list endpoint is
//         typically `nil` (the server protects the full key), so the
//         comparison was almost always false. We now track the active
//         Mind's `id` via `ActiveMindStore` and clear the key when the
//         deleted Mind's ID matches.
//    M.2  The two `.alert(isPresented:)` modifiers have been refactored
//         into a single `.alert(item:)` driven by an `Identifiable`
//         enum. iOS 15 only reliably fires one alert per view when
//         multiple `.alert(isPresented:)` modifiers are stacked; the
//         enum pattern is the documented workaround and also gives
//         VoiceOver a single, coherent alert presentation.
//    M.3  The "Create Mind" sheet now reliably dismisses after the
//         "Use this Mind & Close" action by routing through the same
//         `ActiveMindStore` + dismiss path. The Cancel button also
//         dismisses after creation, preserving the just-created Mind
//         in the parent list (the prior behaviour) but no longer
//         leaving the sheet stuck open if the network call raced.
//
//  Review fixes (round 2):
//    M.4  Error UI was doubled. `loadMinds()` failures set
//         `alertState = .error(...)`, which drove BOTH the
//         full-screen `errorState` placeholder (with Retry button)
//         AND the `.alert(item:)` popup — the user saw the same
//         message twice and had to dismiss both. Split the states:
//         a new `loadError` drives the placeholder (which only makes
//         sense when the list is empty), and `alertState` now drives
//         only the alert — used for delete-confirmation AND for
//         delete-failure errors (where the list is still showing and
//         a placeholder would be inappropriate). This also fixes the
//         related bug where dismissing the alert niled out
//         `alertState`, which simultaneously hid the placeholder and
//         its Retry button, leaving the user with no recovery path.
//    M.5  `MindRowView.isCopied` was a dead parameter — declared and
//         passed in by the parent but never read in the row body.
//         Wired it to a transient "Copied ✓" label next to the
//         Copy Key button so the user actually gets feedback that
//         the clipboard write succeeded (previously there was no
//         visual confirmation at all).
//    M.6  Programmatic refresh (toolbar button) showed no loading
//         indicator — `.refreshable` only shows the system spinner
//         for pull-to-refresh, not for `Task { await loadMinds() }`.
//         Added an overlay `ProgressView` that appears whenever
//         `isLoading` is true and the list is non-empty, so the user
//         gets feedback that a refresh is in progress.
//
//  Architectural note (MVVM violation — tracked as technical debt):
//    Both `MindManagementView` and its embedded `CreateMindView` hold
//    their own `SynapseAPI.shared` reference and call `listMinds`,
//    `createMind`, `deleteMind` directly. The MVVM contract in
//    `documentation/architecture.md` requires Views to access the
//    service layer only through a ViewModel. The proper fix is to
//    extract a `MindManagementViewModel` that owns the `minds` /
//    `isLoading` / `loadError` / `alertState` state and exposes async
//    `loadMinds()`, `createMind(name:description:)`, and
//    `deleteMind(_:)` methods; the View would then observe the
//    ViewModel via `@StateObject` and contain no `SynapseAPI`
//    reference. The refactor is intentionally deferred because the
//    view's M.1–M.6 invariants (especially the `alertState` enum
//    pattern and the `loadError` vs `alertState` split) need careful
//    migration to avoid reintroducing the doubled-alert UI bug.

import SwiftUI

struct MindManagementView: View {

    @EnvironmentObject private var auth: AuthManager

    @State private var minds: [Mind] = []
    @State private var isLoading = false
    @State private var showingCreateSheet = false
    @State private var copiedKeyId: String?

    /// M.4: Drives the full-screen error placeholder. Set only by
    /// `loadMinds()` failures (where the list is empty and a
    /// placeholder is the appropriate UI). `deleteMind()` failures
    /// use `alertState` instead, because the list is still showing
    /// and a placeholder would hide valid data.
    @State private var loadError: String?

    /// Single source of truth for which alert (if any) is presented.
    /// Uses the `Identifiable` enum pattern so SwiftUI renders at most
    /// one alert at a time — iOS 15 does not reliably fire multiple
    /// `.alert(isPresented:)` modifiers attached to the same view.
    ///
    /// M.4: Previously also drove the full-screen error placeholder,
    /// which caused the placeholder and the alert to appear
    /// simultaneously for the same error. Now drives ONLY the alert;
    /// the placeholder is driven by `loadError`.
    @State private var alertState: MindAlertState?

    private let api = SynapseAPI.shared

    var body: some View {
        NavigationView {
            Group {
                if isLoading && minds.isEmpty {
                    loadingState
                } else if let errorMessage = loadError {
                    // M.4: Placeholder is driven by `loadError`, not
                    // `alertState`. This decouples the placeholder
                    // (shown only when the list is empty) from the
                    // alert (shown for delete-confirm and delete-
                    // failure), so the two no longer appear at the
                    // same time for the same error.
                    errorState(errorMessage)
                } else if minds.isEmpty {
                    emptyState
                } else {
                    mindList
                }
            }
            // M.6: Loading overlay for programmatic refresh. The
            // `.refreshable` modifier only shows the system spinner
            // when the user pulls to refresh — tapping the toolbar
            // refresh button (or any other `Task { await loadMinds() }`)
            // previously gave no visual feedback at all. This overlay
            // appears at the top of the list whenever `isLoading` is
            // true and the list is non-empty (when the list is empty,
            // the full-screen `loadingState` already covers it).
            .overlay(alignment: .top) {
                if isLoading && !minds.isEmpty {
                    ProgressView()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.appSecondaryBackground)
                        .clipShape(Capsule())
                        .shadow(radius: 2)
                        .padding(.top, 8)
                        .accessibilityLabel(NSLocalizedString("mindmanagement.loading", comment: ""))
                }
            }
            .navigationTitle(LocalizedStringKey("mindmanagement.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingCreateSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel(NSLocalizedString("mindmanagement.accessibility.create_new", comment: ""))
                }
                ToolbarItem(placement: .navigation) {
                    Button {
                        Task { await loadMinds() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel(NSLocalizedString("mindmanagement.accessibility.refresh", comment: ""))
                }
            }
            .refreshable {
                await loadMinds()
            }
            .task {
                await loadMinds()
            }
            .sheet(isPresented: $showingCreateSheet) {
                CreateMindView { newMind in
                    minds.append(newMind)
                    minds.sort(by: { (($0.created_at ?? 0) > ($1.created_at ?? 0)) })
                }
            }
            // M.2: Single alert modifier driven by an Identifiable
            // enum — see `MindAlertState` below. Both the error and
            // the delete-confirmation paths funnel through this one
            // modifier so iOS 15 reliably shows whichever alert was
            // most recently requested.
            .alert(item: $alertState) { state in
                switch state {
                case .error(let message):
                    return Alert(
                        title: Text(LocalizedStringKey("common.error")),
                        message: Text(message),
                        dismissButton: .default(Text(LocalizedStringKey("common.ok")))
                    )
                case .deleteConfirm(let mind):
                    return Alert(
                        title: Text(LocalizedStringKey("mindmanagement.delete_title")),
                        message: Text(String(format: NSLocalizedString("mindmanagement.delete_confirm", comment: ""), mind.name)),
                        primaryButton: .destructive(Text(LocalizedStringKey("common.delete"))) {
                            Task { await deleteMind(mind) }
                        },
                        secondaryButton: .cancel(Text(LocalizedStringKey("common.cancel")))
                    )
                }
            }
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
    }

    // MARK: - States

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text(LocalizedStringKey("mindmanagement.loading"))
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(NSLocalizedString("mindmanagement.loading", comment: ""))
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundColor(.red)
                .accessibilityHidden(true)
            Text(LocalizedStringKey("mindmanagement.error_title"))
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button(LocalizedStringKey("common.retry")) {
                Task { await loadMinds() }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint(NSLocalizedString("mindmanagement.accessibility.retry_hint", comment: ""))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "brain.head.profile")
                .font(.system(size: 48))
                .foregroundStyle(
                    LinearGradient(
                        colors: [.accentColor, .accentColor.opacity(0.6)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .accessibilityHidden(true)
            Text(LocalizedStringKey("mindmanagement.empty.title"))
                .font(.headline)
            Text(LocalizedStringKey("mindmanagement.empty.description"))
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                showingCreateSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text(LocalizedStringKey("mindmanagement.empty.create_button"))
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(NSLocalizedString("mindmanagement.empty.title", comment: ""))
    }

    private var mindList: some View {
        List {
            ForEach(minds) { mind in
                MindRowView(
                    mind: mind,
                    isCopied: copiedKeyId == mind.id,
                    isActive: ActiveMindStore.isActive(mind.id),
                    onCopyKey: { copyKey(mind) },
                    onSetKey: { setKey(mind) },
                    onDelete: {
                        alertState = .deleteConfirm(mind)
                    }
                )
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Actions

    private func loadMinds() async {
        isLoading = true
        // M.4: Clear the placeholder error (not the alert state —
        // clearing `alertState` here would dismiss a pending
        // delete-confirm alert if the user refreshed while one was
        // up). The alert state is only cleared on a successful load
        // below, so a transient network failure during a refresh
        // doesn't wipe a delete-confirm the user hasn't answered yet.
        loadError = nil
        do {
            minds = try await api.listMinds()
            minds.sort(by: { (($0.created_at ?? 0) > ($1.created_at ?? 0)) })
            // Clear any stale delete-error alert now that the list is
            // fresh — but preserve a pending deleteConfirm, because
            // the user may have tapped delete and not yet answered.
            if case .error = alertState { alertState = nil }
        } catch let apiError as SynapseAPIError {
            // M.4: Load failures drive the placeholder via
            // `loadError`, NOT the alert. This prevents the
            // placeholder and alert from appearing simultaneously
            // for the same error.
            loadError = apiError.errorDescription ?? NSLocalizedString("common.error", comment: "")
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func deleteMind(_ mind: Mind) async {
        do {
            try await api.deleteMind(id: mind.id)
            minds.removeAll(where: { $0.id == mind.id })
            // M.1: If the deleted Mind was the active one, clear the
            // active Mind Key and the stored active Mind ID together.
            // The previous implementation compared `api.mindKey ==
            // mind.mind_key`, but `mind.mind_key` from the list
            // endpoint is typically nil — so the comparison almost
            // never fired. We now match by Mind ID via
            // `ActiveMindStore`, which is the correct identifier
            // (the server returns `mind.id` reliably on list).
            if ActiveMindStore.isActive(mind.id) {
                api.setMindKey("")
                ActiveMindStore.setActive(nil)
            }
        } catch let apiError as SynapseAPIError {
            // M.4: Delete failures use the alert (not the
            // placeholder) because the list is still showing valid
            // data — a placeholder would hide it.
            alertState = .error(apiError.errorDescription ?? NSLocalizedString("common.error", comment: ""))
        } catch {
            alertState = .error(error.localizedDescription)
        }
    }

    /// Copies the Mind Key to the clipboard (only available for newly
    /// created Minds that return the full key).
    private func copyKey(_ mind: Mind) {
        guard let key = mind.mind_key, !key.isEmpty else { return }
        #if os(iOS)
        UIPasteboard.general.string = key
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        #endif

        copiedKeyId = mind.id
        // Reset the "copied" indicator after 2 seconds.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if copiedKeyId == mind.id {
                copiedKeyId = nil
            }
        }
    }

    /// Sets the Mind Key as the active key for the Memory Browser.
    ///
    /// M.1: We now also persist the Mind's `id` via
    /// `ActiveMindStore` so that `deleteMind` can later determine
    /// whether to clear the active key. This only works for Minds
    /// whose `mind_key` is locally available (i.e. just-created
    /// Minds) — for Minds from the list endpoint, `mind_key` is
    /// typically nil and `setKey` is a no-op anyway.
    private func setKey(_ mind: Mind) {
        guard let key = mind.mind_key, !key.isEmpty else { return }
        api.setMindKey(key)
        ActiveMindStore.setActive(mind.id)
        alertState = nil
        // Show a brief confirmation.
        copiedKeyId = mind.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if copiedKeyId == mind.id {
                copiedKeyId = nil
            }
        }
    }
}

// MARK: - Alert state

/// Identifiable enum that drives the single `.alert(item:)` modifier
/// on `MindManagementView`. iOS 15 reliably fires only one alert per
/// view when multiple `.alert(isPresented:)` modifiers are stacked;
/// funneling both the error and delete-confirm cases through a single
/// `.alert(item:)` is the documented workaround.
///
/// Internal (not private) so the review regression tests in
/// `SettingsMemoryReviewTests.swift` can verify the ID stability
/// that SwiftUI relies on to present the correct alert.
enum MindAlertState: Identifiable {
    case error(String)
    case deleteConfirm(Mind)

    var id: String {
        switch self {
        case .error(let message): return "error-\(message.hashValue)"
        case .deleteConfirm(let mind): return "delete-\(mind.id)"
        }
    }

    /// Returns the embedded error message when this state is `.error`,
    /// otherwise `nil`. Kept for test introspection and potential
    /// future use; the view body now uses `loadError` (a separate
    /// `@State`) to drive the full-screen error placeholder, so this
    /// property no longer participates in the view's render path.
    var errorMessage: String? {
        switch self {
        case .error(let message): return message
        case .deleteConfirm: return nil
        }
    }
}

// MARK: - Mind Row

private struct MindRowView: View {
    let mind: Mind
    /// M.5: Briefly `true` after the user taps "Copy Key" or
    /// "Use this Mind", so the row can show a transient
    /// "Copied ✓" / "Set ✓" confirmation. Previously this
    /// parameter was declared but never read, leaving the user
    /// with no visual feedback that the clipboard write
    /// succeeded.
    let isCopied: Bool
    let isActive: Bool
    let onCopyKey: () -> Void
    let onSetKey: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "brain")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(mind.name)
                            .font(.headline)
                        if isActive {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(.green)
                                .accessibilityHidden(true)
                        }
                    }
                    if let desc = mind.description, !desc.isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }

            // Metadata
            if let created = mind.createdDate {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.caption2)
                    Text(String(format: NSLocalizedString("mindmanagement.created_format", comment: ""), created.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption2)
                }
                .foregroundColor(.secondary)
                .accessibilityLabel(String(format: NSLocalizedString("mindmanagement.accessibility.created_on_format", comment: ""), created.formatted(date: .abbreviated, time: .shortened)))
            }

            // Action buttons
            HStack(spacing: 12) {
                if mind.hasMindKey {
                    Button {
                        onSetKey()
                    } label: {
                        Label(LocalizedStringKey(isActive ? "mindmanagement.set_active" : "mindmanagement.use_mind"), systemImage: "checkmark.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint(NSLocalizedString("mindmanagement.accessibility.set_active_hint", comment: ""))

                    HStack(spacing: 4) {
                        Button {
                            onCopyKey()
                        } label: {
                            Label(LocalizedStringKey("mindmanagement.copy_key"), systemImage: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityHint(NSLocalizedString("mindmanagement.accessibility.copy_key_hint", comment: ""))

                        // M.5: Transient "Copied ✓" indicator that
                        // appears for ~2 seconds after the user taps
                        // Copy Key (or Use this Mind, which reuses
                        // the same `copiedKeyId` state in the parent).
                        // Gives the user confirmation that the
                        // clipboard write actually succeeded —
                        // previously there was no feedback at all.
                        if isCopied {
                            Image(systemName: "checkmark")
                                .font(.caption2)
                                .foregroundColor(.green)
                                .accessibilityHidden(true)
                        }
                    }
                } else {
                    Text(LocalizedStringKey("mindmanagement.key_not_available"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .italic()
                }

                Spacer()

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(format: NSLocalizedString("mindmanagement.accessibility.delete_format", comment: ""), mind.name))
                .accessibilityHint(NSLocalizedString("mindmanagement.accessibility.delete_hint", comment: ""))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(mindRowAccessibilityLabel)
    }

    private var mindRowAccessibilityLabel: String {
        var parts: [String] = [String(format: NSLocalizedString("mindmanagement.accessibility.mind_label_format", comment: ""), mind.name)]
        if let desc = mind.description, !desc.isEmpty {
            parts.append(String(format: NSLocalizedString("mindmanagement.accessibility.description_label_format", comment: ""), desc))
        }
        parts.append(NSLocalizedString(mind.hasMindKey ? "mindmanagement.accessibility.key_available" : "mindmanagement.accessibility.key_not_available", comment: ""))
        if isActive {
            parts.append(NSLocalizedString("mindmanagement.accessibility.is_active", comment: ""))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Create Mind View

private struct CreateMindView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var description: String = ""
    @State private var isCreating = false
    @State private var error: String?
    @State private var createdMind: Mind?
    // Bug J4.1: Tracks whether the user just tapped "Copy to Clipboard"
    // so we can show a transient "Copied ✓" confirmation next to the
    // button. Previously the clipboard write happened silently — the
    // user had no way to know it succeeded, and the warning "Copy it
    // now — you won't be able to see it again" carried extra weight
    // because there was no feedback that the copy actually happened.
    @State private var didCopyKey = false

    let onCreated: (Mind) -> Void

    private let api = SynapseAPI.shared

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(LocalizedStringKey("mindmanagement.create.section_details"))) {
                    TextField(LocalizedStringKey("mindmanagement.create.name_placeholder"), text: $name)
                        .accessibilityLabel(NSLocalizedString("mindmanagement.create.accessibility.name", comment: ""))
                        .accessibilityHint(NSLocalizedString("mindmanagement.create.accessibility.name_hint", comment: ""))

                    // Note: TextField with axis: .vertical is iOS 16+.
                    // The app targets iOS 15+, so we use a standard
                    // single-line TextField for the description instead.
                    TextField(LocalizedStringKey("mindmanagement.create.description_placeholder"), text: $description)
                        .accessibilityLabel(NSLocalizedString("mindmanagement.create.accessibility.description", comment: ""))
                        .accessibilityHint(NSLocalizedString("mindmanagement.create.accessibility.description_hint", comment: ""))
                }

                if let mind = createdMind {
                    Section(header: Text(LocalizedStringKey("mindmanagement.create.section_key"))) {
                        Text(LocalizedStringKey("mindmanagement.create.key_created_desc"))
                            .font(.callout)
                            .foregroundColor(.secondary)

                        if let key = mind.mind_key {
                            // Show the key in a scrollable text field so it's
                            // fully visible even on small screens.
                            ScrollView(.horizontal, showsIndicators: false) {
                                Text(key)
                                    .font(.system(.caption, design: .monospaced))
                                    .padding(8)
                                    .background(Color.appTertiaryBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .textSelection(.enabled)
                            }

                            HStack(spacing: 8) {
                                Button {
                                    #if os(iOS)
                                    UIPasteboard.general.string = key
                                    #elseif os(macOS)
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(key, forType: .string)
                                    #endif
                                    // Bug J4.1: Show a "Copied ✓"
                                    // confirmation for ~2 seconds so
                                    // the user knows the clipboard
                                    // write actually happened.
                                    didCopyKey = true
                                    Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                                        if didCopyKey {
                                            didCopyKey = false
                                        }
                                    }
                                } label: {
                                    Label(LocalizedStringKey("mindmanagement.create.copy_clipboard"), systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderedProminent)

                                if didCopyKey {
                                    Label(LocalizedStringKey("mindmanagement.create.copied"), systemImage: "checkmark")
                                        .font(.caption)
                                        .foregroundColor(.green)
                                        .accessibilityLabel(NSLocalizedString("mindmanagement.create.copied", comment: ""))
                                        .transition(.opacity.combined(with: .scale))
                                }
                            }
                            .animation(.easeInOut(duration: 0.2), value: didCopyKey)

                            Button {
                                // M.1: Track the active Mind ID alongside
                                // the Mind Key so `deleteMind` can later
                                // determine whether to clear the active
                                // key. The previous implementation only
                                // stored the key, so the binding between
                                // "active key" and "which Mind it belongs
                                // to" was lost as soon as the user left
                                // this sheet.
                                api.setMindKey(key)
                                ActiveMindStore.setActive(mind.id)
                                dismiss()
                            } label: {
                                Label(LocalizedStringKey("mindmanagement.create.use_and_close"), systemImage: "checkmark.circle.fill")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                if let error = error {
                    Section {
                        Text(error)
                            .foregroundColor(.red)
                            .font(.callout)
                            .accessibilityLabel(String(format: NSLocalizedString("common.accessibility.error_prefix", comment: ""), error))
                    }
                }
            }
            .navigationTitle(LocalizedStringKey("mindmanagement.create.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button(LocalizedStringKey("common.cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await createMind() }
                    } label: {
                        if isCreating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(LocalizedStringKey("mindmanagement.create.title"))
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating || createdMind != nil)
                    .accessibilityLabel(NSLocalizedString("mindmanagement.create.title", comment: ""))
                    .accessibilityHint(NSLocalizedString("mindmanagement.create.accessibility.create_hint", comment: ""))
                }
            }
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
    }

    private func createMind() async {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }

        isCreating = true
        error = nil
        defer { isCreating = false }

        let trimmedDesc = description.trimmingCharacters(in: .whitespaces)
        do {
            let mind = try await api.createMind(
                name: trimmedName,
                description: trimmedDesc.isEmpty ? nil : trimmedDesc
            )
            createdMind = mind
            onCreated(mind)
        } catch let apiError as SynapseAPIError {
            self.error = apiError.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Platform imports for clipboard

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
