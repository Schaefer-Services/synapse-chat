//
//  MemoryBrowserView.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  Power-User feature (Zyklus B — Bug B.5): Browse and search the
//  Synapse memory store from the iOS app.
//
//  The Synapse backend offers a rich `/memory/*` API (list, search,
//  recall, stats, verify/unverify) that the iOS app previously did not
//  expose. This screen provides:
//    - A searchable list of all memories (GET /memory)
//    - Full-text search (GET /memory/search?q=...)
//    - Tap a memory to see details
//    - Human verification toggle (POST /memory/:id/verify | /unverify)
//    - Pull-to-refresh
//
//  Requires a Mind Key configured in Settings. If no Mind Key is set,
//  the screen shows a helpful empty state with a link to Settings.
//
//  Review fixes (Settings & Memory review):
//    E.1  Search-clear must not wait for the debounce window — when the
//         user taps the search field's clear button, we immediately
//         reload the full list so the UI never shows stale search
//         results alongside an empty query.
//    E.2  Out-of-order responses: a fast type-then-search-then-clear
//         sequence used to let a slow in-flight search overwrite a
//         fresh `loadMemories()` result. A monotonic generation
//         counter now discards any response that isn't from the
//         latest request.
//    E.3  Optimistic verification revert used a captured index, which
//         could go stale if the list was refreshed mid-flight. We now
//         re-find the row by id and prefer the server-returned
//         MemoryEntry over the locally-constructed one.
//    E.4  Pull-to-refresh while a search query is active now clears
//         the query first, so the user isn't shown "all memories"
//         with a non-empty search box.
//    E.5  Refresh toolbar button gained an accessibility label so
//         VoiceOver users know what it does.
//    E.6  Memory row accessibility label now includes the tag list,
//         which was previously hidden from VoiceOver entirely.
//
//  Review fixes (round 2):
//    E.7  `.searchable` was guarded by `#if os(iOS)`, which meant the
//         search bar was unavailable on macOS even though every other
//         part of the view (search state, debouncer, `onChange`)
//         was wired up. The modifier is available on macOS 12+ —
//         moved outside the iOS guard so macOS users can search too.
//    E.8  Error UI was doubled: when `error != nil` the body showed
//         the full-screen `errorState` placeholder (with Retry) AND
//         a `.alert` popup with the same message. The placeholder is
//         now shown only when `memories` is empty (no existing data
//         to keep on screen); when the list has data, the error is
//         surfaced via the alert alone so the user can keep reading
//         their existing memories while acknowledging the failure.
//    E.9  `toggleVerification`'s revert compared only `id` and
//         `verified`, then assigned the captured original `memory`
//         back to the row. A concurrent list refresh that changed
//         other fields (content, updated_at, tags, …) was silently
//         clobbered. The revert now checks the full `MemoryEntry`
//         for equality with the optimistic snapshot — if any field
//         differs (i.e. a refresh landed), we leave the row alone.
//    E.10 `MemoryRowView.onToggleVerify` was a dead parameter —
//         declared, passed in by the parent, but never invoked
//         anywhere in the row body. Removed to stop advertising
//         functionality that doesn't exist; the detail sheet still
//         provides verification toggling.
//
//  Architectural note (MVVM violation — tracked as technical debt):
//    This View holds its own `SynapseAPI.shared` reference and calls
//    `listMemories`, `searchMemories`, `verifyMemory`, `unverifyMemory`
//    directly. The MVVM contract in `documentation/architecture.md`
//    requires Views to access the service layer only through a
//    ViewModel. The proper fix is to extract a `MemoryBrowserViewModel`
//    that owns the `memories`/`isLoading`/`error` state and exposes
//    async `loadMemories()`, `searchMemories(query:)`, and
//    `toggleVerification(for:)` methods; the View would then observe
//    the ViewModel via `@StateObject` and contain no `SynapseAPI`
//    reference. The refactor is intentionally deferred because this
//    view has many interacting state vars (`loadGeneration`,
//    `debouncedSearch`, `selectedMemory`) that must be migrated
//    carefully to avoid regressing the E.1–E.10 fixes above.
//

import SwiftUI

struct MemoryBrowserView: View {

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss

    @State private var memories: [MemoryEntry] = []
    @State private var searchText: String = ""
    @State private var isLoading = false
    @State private var error: String?
    @State private var hasMindKey: Bool = false
    @State private var selectedMemory: MemoryEntry?
    @StateObject private var debouncedSearch = DebouncedSearch(delay: 0.4)

    /// Bug J15.1: Tracks the memory ID whose verify/unverify API call
    /// is currently in flight. Used to:
    ///   1. Guard `toggleVerification` against re-entrant calls (the
    ///      user can't tap the toggle button again until the prior
    ///      call completes).
    ///   2. Disable the toggle button in `MemoryDetailView` so the
    ///      user gets visual feedback that the action is processing.
    ///
    /// Previously, rapid double-taps on the verify button fired two
    /// concurrent API calls. Both used the same `memory` snapshot
    /// (whose `isVerified` doesn't update between taps), so both
    /// called `verifyMemory` — a redundant but harmless server hit.
    /// However, if the first call succeeded and the second failed
    /// (e.g. network blip), the revert logic in the second call's
    /// catch block would clobber the first call's success — flipping
    /// the verified flag back to its pre-toggle state.
    @State private var isVerifyingMemoryId: String?

    /// Monotonic counter incremented at the start of every load/search
    /// request. When an in-flight response returns, we compare its
    /// snapshot of the counter to the current value; if they differ,
    /// a newer request has superseded this one and the response is
    /// discarded. This prevents out-of-order responses from a slow
    /// search overwriting a fresh `loadMemories()` result.
    @State private var loadGeneration: UInt64 = 0

    private let api = SynapseAPI.shared

    var body: some View {
        NavigationView {
            Group {
                if !hasMindKey {
                    noMindKeyState
                } else if isLoading && memories.isEmpty {
                    loadingState
                } else if let error = error, memories.isEmpty {
                    // E.8: Only show the full-screen error placeholder
                    // when there's no existing data to keep on screen.
                    // When the list already has memories, the error is
                    // surfaced via the alert below so the user can keep
                    // reading their existing memories while being
                    // notified of the failure.
                    errorState(error)
                } else if memories.isEmpty && searchText.isEmpty {
                    emptyState
                } else if memories.isEmpty && !searchText.isEmpty {
                    noSearchResultsState
                } else {
                    memoryList
                }
            }
            .navigationTitle(LocalizedStringKey("memorybrowser.title"))
            // E.7: `.searchable` is available on iOS 15+ AND macOS 12+.
            // Previously it was inside `#if os(iOS)`, so macOS users
            // had no search bar even though every other piece of the
            // search machinery (state, debouncer, onChange) was
            // already cross-platform. Moving it outside the guard
            // restores search on macOS without affecting iOS.
            .searchable(text: $searchText, prompt: LocalizedStringKey("memorybrowser.search_prompt"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await loadMemories() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading || !hasMindKey)
                    .accessibilityLabel(NSLocalizedString("memorybrowser.accessibility.refresh", comment: ""))
                    .accessibilityHint(NSLocalizedString("memorybrowser.accessibility.refresh_hint", comment: ""))
                }
            }
            .refreshable {
                // E.4: Clearing the search box first ensures the refresh
                // doesn't leave the UI showing "all memories" with a
                // non-empty search box — a confusing state where the
                // user can't tell whether their filter is still applied.
                if !searchText.isEmpty {
                    searchText = ""
                    debouncedSearch.reset()
                }
                await loadMemories()
            }
            .task {
                hasMindKey = api.hasMindKey
                if hasMindKey {
                    await loadMemories()
                }
            }
            .onChange(of: searchText) { newValue in
                // E.1: When the user clears the search field (either by
                // tapping the X button or by deleting all characters),
                // we MUST NOT wait for the debounce window before
                // reloading — otherwise the UI shows stale search
                // results next to an empty search box for 400 ms,
                // which looks broken.
                //
                // Empty input → reload immediately and reset the
                // debouncer so a stale "hello" emission can't land
                // later and re-trigger a search.
                if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                    debouncedSearch.reset()
                    Task { await loadMemories() }
                    return
                }
                // Bug E.2: Debounce search to avoid firing an API call on
                // every keystroke. The DebouncedSearch helper coalesces rapid
                // changes into a single emission after a 400ms quiet period.
                debouncedSearch.schedule(newValue)
            }
            // Observe the debounced query for the actual API call.
            .onChange(of: debouncedSearch.debouncedQuery) { query in
                Task {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        await loadMemories()
                    } else {
                        await searchMemories(query: query)
                    }
                }
            }
            // E.8: The alert is only presented when there's an error AND
            // the list has existing data. When the list is empty, the
            // full-screen `errorState` placeholder (with its Retry
            // button) is the sole error UI — showing both at once was
            // redundant and annoyed users with two dismiss gestures for
            // the same message.
            .alert(LocalizedStringKey("common.error"), isPresented: Binding(
                get: { error != nil && !memories.isEmpty },
                set: { if !$0 { error = nil } }
            ), actions: {
                Button(LocalizedStringKey("common.ok"), role: .cancel) { }
            }, message: {
                Text(error ?? "")
            })
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
    }

    // MARK: - States

    private var noMindKeyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "key.slash")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(LocalizedStringKey("memorybrowser.no_mind_key.title"))
                .font(.headline)
            Text(LocalizedStringKey("memorybrowser.no_mind_key.description"))
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            // Bug J3.1: The previous "no Mind Key" state was a dead end
            // — the description told the user to configure a key in
            // Settings → Mind Key, but the user was already INSIDE
            // Settings (the Memory Browser is pushed from Settings via
            // a NavigationLink). There was no button to go back, so the
            // user had to use the system back gesture / chevron, which
            // is non-obvious. Adding an explicit "Go to Mind Key"
            // button that dismisses the pushed view returns the user
            // to the Settings screen where they can paste or create a
            // Mind Key.
            Button {
                dismiss()
            } label: {
                Label(LocalizedStringKey("memorybrowser.no_mind_key.button"), systemImage: "chevron.left")
                    .frame(minHeight: 44) // Bug C.1: minimum touch target
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint(NSLocalizedString("memorybrowser.accessibility.no_mind_key_button_hint", comment: ""))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text(LocalizedStringKey("memorybrowser.loading"))
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(NSLocalizedString("memorybrowser.loading", comment: ""))
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundColor(.red)
                .accessibilityHidden(true)
            Text(LocalizedStringKey("memorybrowser.error_title"))
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button(LocalizedStringKey("common.retry")) {
                Task { await loadMemories() }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint(NSLocalizedString("memorybrowser.accessibility.retry_hint", comment: ""))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "brain")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(LocalizedStringKey("memorybrowser.empty.title"))
                .font(.headline)
            Text(LocalizedStringKey("memorybrowser.empty.description"))
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(NSLocalizedString("memorybrowser.empty.title", comment: ""))
    }

    private var noSearchResultsState: some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(String(format: NSLocalizedString("memorybrowser.no_results_for", comment: ""), searchText))
                .font(.headline)
            Text(LocalizedStringKey("memorybrowser.no_results_hint"))
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var memoryList: some View {
        List {
            ForEach(memories) { memory in
                // E.10: `onToggleVerify` removed — it was a dead
                // parameter that was never invoked inside the row.
                // Verification toggling is available via the detail
                // sheet (tap a row to open it).
                MemoryRowView(memory: memory)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedMemory = memory
                    }
            }
        }
        .listStyle(.insetGrouped)
        .sheet(item: $selectedMemory) { memory in
            // Bug J15.1: Pass `isVerifying` so the detail view can
            // disable the toggle button while the API call is in
            // flight, preventing re-entrant calls.
            MemoryDetailView(
                memory: memory,
                isVerifying: isVerifyingMemoryId == memory.id
            ) {
                Task {
                    await toggleVerification(memory)
                    selectedMemory = nil
                }
            }
        }
    }

    // MARK: - Actions

    private func loadMemories() async {
        guard api.hasMindKey else {
            hasMindKey = false
            return
        }
        hasMindKey = true
        // E.2: Stamp this request with the current generation. When
        // the response arrives, if `loadGeneration` has advanced past
        // this snapshot, the response is silently discarded.
        let generation = bumpGeneration()
        isLoading = true
        error = nil
        do {
            let result = try await api.listMemories(limit: 100)
            guard generation == loadGeneration else { return }
            memories = result
        } catch let apiError as SynapseAPIError {
            guard generation == loadGeneration else { return }
            error = apiError.errorDescription
        } catch {
            guard generation == loadGeneration else { return }
            self.error = error.localizedDescription
        }
        if generation == loadGeneration {
            isLoading = false
        }
    }

    private func searchMemories(query: String) async {
        guard api.hasMindKey else { return }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            await loadMemories()
            return
        }
        let generation = bumpGeneration()
        isLoading = true
        error = nil
        do {
            let result = try await api.searchMemories(query: trimmed)
            guard generation == loadGeneration else { return }
            memories = result
        } catch let apiError as SynapseAPIError {
            guard generation == loadGeneration else { return }
            error = apiError.errorDescription
        } catch {
            guard generation == loadGeneration else { return }
            self.error = error.localizedDescription
        }
        if generation == loadGeneration {
            isLoading = false
        }
    }

    /// Atomically advances `loadGeneration` and returns the new value
    /// as the snapshot for the in-flight request.
    ///
    /// `@State` writes are MainActor-isolated in SwiftUI; the only
    /// callers of `loadMemories` / `searchMemories` are MainActor
    /// `Task`s spawned from `.task` / `.onChange` / `.refreshable`,
    /// so there is no real data race here. The "atomicity" we need
    /// is just: each request captures a unique generation value, and
    /// any later request that supersedes it increments the counter.
    @discardableResult
    private func bumpGeneration() -> UInt64 {
        loadGeneration &+= 1
        return loadGeneration
    }

    private func toggleVerification(_ memory: MemoryEntry) async {
        // Bug J15.1: Re-entrancy guard. If a toggle is already in
        // flight for this memory, ignore the duplicate tap. The
        // detail view's button is also disabled via `isVerifying`
        // while this is set, but the guard here is the definitive
        // protection — it covers the edge case where the user
        // dismisses the sheet and re-opens it before the prior call
        // completes.
        guard isVerifyingMemoryId != memory.id else { return }
        isVerifyingMemoryId = memory.id
        defer { isVerifyingMemoryId = nil }

        // E.3: Optimistic update — flip the verified flag locally so
        // the UI responds without a full reload. We snapshot the
        // row by id (not by index) so a concurrent list refresh
        // can't cause us to clobber the wrong row on revert.
        let memoryId = memory.id
        let optimistic = MemoryEntry(
            id: memory.id,
            content: memory.content,
            category: memory.category,
            tags: memory.tags,
            source: memory.source,
            confidence: memory.confidence,
            created_at: memory.created_at,
            updated_at: memory.updated_at,
            verified: !memory.isVerified
        )
        if let index = memories.firstIndex(where: { $0.id == memoryId }) {
            memories[index] = optimistic
        }

        do {
            // The API returns the canonical updated MemoryEntry —
            // prefer it over our optimistic struct so server-side
            // changes (e.g. a new `updated_at`, or a different
            // `verified` value if another client toggled in
            // parallel) are reflected.
            let serverResult: MemoryEntry
            if memory.isVerified {
                serverResult = try await api.unverifyMemory(id: memory.id)
            } else {
                serverResult = try await api.verifyMemory(id: memory.id)
            }
            // Re-find by id — the row may have moved if the list
            // was refreshed while the API call was in flight.
            if let index = memories.firstIndex(where: { $0.id == memoryId }) {
                memories[index] = serverResult
            }
        } catch let apiError as SynapseAPIError {
            // E.9: Revert only if the row is STILL exactly our
            // optimistic snapshot. If any field differs, a
            // concurrent refresh has replaced the row and we must
            // not clobber the server-fresh data — even if the
            // `verified` field happens to match our optimistic
            // value, because the other fields (content,
            // updated_at, …) are newer than the original we'd
            // otherwise write back.
            revertOptimisticVerify(memoryId: memoryId, optimistic: optimistic, original: memory)
            self.error = apiError.errorDescription
        } catch {
            revertOptimisticVerify(memoryId: memoryId, optimistic: optimistic, original: memory)
            self.error = error.localizedDescription
        }
    }

    /// Reverts the optimistic verification flip for the row with the
    /// given id.
    ///
    /// E.9: The previous implementation compared only `id` and
    /// `verified`, then assigned the captured original `memory`
    /// back to the row. A concurrent list refresh that changed any
    /// other field (content, updated_at, tags, …) was silently
    /// clobbered because the check passed. We now compare the full
    /// `MemoryEntry` for equality with the optimistic snapshot — if
    /// any field differs, the row has been refreshed and we leave it
    /// alone (the server's data is more recent than our captured
    /// original).
    private func revertOptimisticVerify(
        memoryId: String,
        optimistic: MemoryEntry,
        original: MemoryEntry
    ) {
        guard let index = memories.firstIndex(where: { $0.id == memoryId }) else { return }
        // Delegate the revert decision to the pure static helper so
        // the logic can be unit-tested without a live view instance.
        if let reverted = Self.revertedVerifyEntry(
            current: memories[index],
            optimistic: optimistic,
            original: original
        ) {
            memories[index] = reverted
        }
    }

    /// Pure function that decides whether to revert an optimistic
    /// verification flip.
    ///
    /// Returns the entry to write back (the `original`) when the
    /// row is still exactly the `optimistic` snapshot — i.e. no
    /// concurrent refresh has replaced it. Returns `nil` when any
    /// field differs, signalling that a refresh landed and the
    /// server-fresh data should be preserved.
    ///
    /// Extracted as a static, pure function so the revert logic can
    /// be unit-tested without instantiating the SwiftUI view (which
    /// would require a `ViewInspector` or similar harness).
    ///
    /// `internal` (not `private`) so the regression tests in
    /// `SettingsMemoryReviewTests.swift` can exercise both branches.
    static func revertedVerifyEntry(
        current: MemoryEntry,
        optimistic: MemoryEntry,
        original: MemoryEntry
    ) -> MemoryEntry? {
        // Only revert if the row is EXACTLY our optimistic state.
        // `MemoryEntry` conforms to `Equatable` via synthesized
        // conformance, so this compares every field. If a
        // concurrent refresh has changed even one field (e.g.
        // `updated_at`), the comparison fails and we skip the
        // revert, preserving the server-fresh data.
        guard current == optimistic else { return nil }
        return original
    }
}

// MARK: - Memory Row

private struct MemoryRowView: View {
    let memory: MemoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: memory.categoryIcon)
                    .font(.caption)
                    .foregroundColor(.accentColor)
                    .accessibilityHidden(true)
                if let category = memory.category {
                    Text(category.capitalized)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(.secondary)
                }
                if let confidence = memory.confidenceLabel {
                    Text("· \(confidence)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if memory.isVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                        .accessibilityHidden(true)
                }
            }
            Text(memory.content)
                .font(.callout)
                .lineLimit(3)
                .truncationMode(.tail)
            if let tags = memory.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12))
                                .clipShape(Capsule())
                        }
                    }
                }
                // Tags are still announced via the combined
                // accessibility label below — hiding the visual
                // scroll view from VoiceOver avoids reading every
                // tag twice (once visually, once via the label).
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        // Bug C.4: Combined accessibility label so VoiceOver users get
        // the full context in one swipe, without navigating sub-elements.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(memoryRowAccessibilityLabel)
        .accessibilityHint(NSLocalizedString("memorybrowser.accessibility.see_details_hint", comment: ""))
        .accessibilityAddTraits(.isButton)
    }

    /// Builds a combined accessibility label for VoiceOver.
    ///
    /// E.6: Tags are now included in the spoken label so VoiceOver
    /// users hear them as part of the memory's description. They were
    /// previously hidden via `accessibilityHidden(true)` on the tag
    /// scroll view AND omitted from the combined label — leaving
    /// VoiceOver users with no way to learn the tags at all.
    private var memoryRowAccessibilityLabel: String {
        var parts: [String] = [NSLocalizedString("memorybrowser.accessibility.memory_label", comment: "")]
        // Include a truncated content preview.
        let preview = memory.content.prefix(100)
        parts.append(String(preview))
        if let category = memory.category {
            parts.append(String(format: NSLocalizedString("memorybrowser.accessibility.category_prefix", comment: ""), category.capitalized))
        }
        if let confidence = memory.confidenceLabel {
            parts.append(String(format: NSLocalizedString("memorybrowser.accessibility.confidence_prefix", comment: ""), confidence))
        }
        if let tags = memory.tags, !tags.isEmpty {
            parts.append(String(format: NSLocalizedString("memorybrowser.accessibility.tags_prefix", comment: ""), tags.joined(separator: ", ")))
        }
        parts.append(NSLocalizedString(memory.isVerified ? "memorybrowser.accessibility.verified" : "memorybrowser.accessibility.not_verified", comment: ""))
        return parts.joined(separator: ", ")
    }
}

// MARK: - Memory Detail

private struct MemoryDetailView: View {
    let memory: MemoryEntry
    /// Bug J15.1: True while the verify/unverify API call is in
    /// flight. Disables the toggle button and shows a ProgressView
    /// so the user gets visual feedback that the action is processing
    /// and can't tap the button again.
    var isVerifying: Bool = false
    let onToggleVerify: () -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Content
                    VStack(alignment: .leading, spacing: 8) {
                        Text(LocalizedStringKey("memorybrowser.detail.content"))
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.secondary)
                        Text(memory.content)
                            .font(.body)
                            .textSelection(.enabled)
                    }

                    Divider()

                    // Metadata
                    VStack(alignment: .leading, spacing: 12) {
                        if let category = memory.category {
                            detailRow(label: NSLocalizedString("memorybrowser.detail.category", comment: ""), value: category.capitalized)
                        }
                        if let source = memory.source {
                            detailRow(label: NSLocalizedString("memorybrowser.detail.source", comment: ""), value: source)
                        }
                        if let confidence = memory.confidenceLabel {
                            detailRow(label: NSLocalizedString("memorybrowser.detail.confidence", comment: ""), value: confidence)
                        }
                        if let date = memory.createdDate {
                            detailRow(label: NSLocalizedString("memorybrowser.detail.created", comment: ""), value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let date = memory.updatedDate {
                            detailRow(label: NSLocalizedString("memorybrowser.detail.updated", comment: ""), value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        detailRow(label: NSLocalizedString("memorybrowser.detail.verified", comment: ""), value: NSLocalizedString(memory.isVerified ? "memorybrowser.detail.yes" : "memorybrowser.detail.no", comment: ""))
                    }

                    if let tags = memory.tags, !tags.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(LocalizedStringKey("memorybrowser.detail.tags"))
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundColor(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(tags, id: \.self) { tag in
                                        Text("#\(tag)")
                                            .font(.caption)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.accentColor.opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    // Verify / Unverify button
                    Button {
                        onToggleVerify()
                    } label: {
                        HStack {
                            Spacer()
                            if isVerifying {
                                // Bug J15.1: Show a spinner instead of
                                // the icon while the API call is in
                                // flight, so the user gets visual
                                // feedback that the action is processing.
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: memory.isVerified ? "xmark.seal" : "checkmark.seal.fill")
                            }
                            Text(LocalizedStringKey(isVerifying
                                ? "memorybrowser.detail.verifying"
                                : (memory.isVerified ? "memorybrowser.detail.revoke_verification" : "memorybrowser.detail.mark_verified")))
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .frame(minHeight: 44) // Bug C.1: minimum touch target
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(memory.isVerified ? .red : .green)
                    // Bug J15.1: Disable the button while the API
                    // call is in flight to prevent re-entrant taps.
                    .disabled(isVerifying)
                    .accessibilityLabel(NSLocalizedString(memory.isVerified ? "memorybrowser.accessibility.revoke_verification" : "memorybrowser.accessibility.mark_verified", comment: ""))
                    .accessibilityHint(NSLocalizedString(memory.isVerified
                        ? "memorybrowser.accessibility.revoke_hint"
                        : "memorybrowser.accessibility.verify_hint", comment: ""))
                }
                .padding(20)
            }
            .navigationTitle(LocalizedStringKey("memorybrowser.detail.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.callout)
        }
    }
}
