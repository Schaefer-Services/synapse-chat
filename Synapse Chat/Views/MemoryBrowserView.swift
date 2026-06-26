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

import SwiftUI

struct MemoryBrowserView: View {

    @EnvironmentObject private var auth: AuthManager

    @State private var memories: [MemoryEntry] = []
    @State private var searchText: String = ""
    @State private var isLoading = false
    @State private var error: String?
    @State private var hasMindKey: Bool = false
    @State private var selectedMemory: MemoryEntry?
    @StateObject private var debouncedSearch = DebouncedSearch(delay: 0.4)

    private let api = SynapseAPI.shared

    var body: some View {
        NavigationView {
            Group {
                if !hasMindKey {
                    noMindKeyState
                } else if isLoading && memories.isEmpty {
                    loadingState
                } else if let error = error {
                    errorState(error)
                } else if memories.isEmpty && searchText.isEmpty {
                    emptyState
                } else if memories.isEmpty && !searchText.isEmpty {
                    noSearchResultsState
                } else {
                    memoryList
                }
            }
            .navigationTitle("Memories")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search memories…")
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await loadMemories() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading || !hasMindKey)
                }
            }
            .refreshable {
                await loadMemories()
            }
            .task {
                hasMindKey = api.hasMindKey
                if hasMindKey {
                    await loadMemories()
                }
            }
            .onChange(of: searchText) { newValue in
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
            .alert("Error", isPresented: Binding(
                get: { error != nil },
                set: { if !$0 { error = nil } }
            ), actions: {
                Button("OK", role: .cancel) { }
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
            Text("No Mind Key configured")
                .font(.headline)
            Text("The memory browser requires a Mind Key. You can configure one in Settings → Mind Key.")
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("Loading memories…")
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundColor(.red)
            Text("Could not load memories")
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Retry") {
                Task { await loadMemories() }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "brain")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("No memories yet")
                .font(.headline)
            Text("Your AI hasn't stored any memories yet. Memories are created automatically as you chat.")
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noSearchResultsState: some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("No results for \"\(searchText)\"")
                .font(.headline)
            Text("Try a different search term.")
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var memoryList: some View {
        List {
            ForEach(memories) { memory in
                MemoryRowView(memory: memory) {
                    Task { await toggleVerification(memory) }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedMemory = memory
                }
            }
        }
        .listStyle(.insetGrouped)
        .sheet(item: $selectedMemory) { memory in
            MemoryDetailView(memory: memory) {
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
        isLoading = true
        error = nil
        do {
            memories = try await api.listMemories(limit: 100)
        } catch let apiError as SynapseAPIError {
            error = apiError.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func searchMemories(query: String) async {
        guard api.hasMindKey else { return }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            await loadMemories()
            return
        }
        isLoading = true
        error = nil
        do {
            memories = try await api.searchMemories(query: trimmed)
        } catch let apiError as SynapseAPIError {
            error = apiError.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func toggleVerification(_ memory: MemoryEntry) async {
        // Optimistic update: flip the verified flag in the local list
        // immediately so the UI responds without a full reload.
        let index = memories.firstIndex(where: { $0.id == memory.id })
        let newVerified: Bool? = !memory.isVerified
        if let index = index {
            memories[index] = MemoryEntry(
                id: memory.id,
                content: memory.content,
                category: memory.category,
                tags: memory.tags,
                source: memory.source,
                confidence: memory.confidence,
                created_at: memory.created_at,
                updated_at: memory.updated_at,
                verified: newVerified
            )
        }

        do {
            if memory.isVerified {
                _ = try await api.unverifyMemory(id: memory.id)
            } else {
                _ = try await api.verifyMemory(id: memory.id)
            }
            // No full reload needed — the optimistic update is already applied.
        } catch let apiError as SynapseAPIError {
            // Revert the optimistic update on failure.
            if let index = index {
                memories[index] = memory
            }
            self.error = apiError.errorDescription
        } catch {
            // Revert the optimistic update on failure.
            if let index = index {
                memories[index] = memory
            }
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Memory Row

private struct MemoryRowView: View {
    let memory: MemoryEntry
    let onToggleVerify: () -> Void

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
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        // Bug C.4: Combined accessibility label so VoiceOver users get
        // the full context in one swipe, without navigating sub-elements.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(memoryRowAccessibilityLabel)
        .accessibilityHint("Double tap to see full details")
        .accessibilityAddTraits(.isButton)
    }

    /// Builds a combined accessibility label for VoiceOver.
    private var memoryRowAccessibilityLabel: String {
        var parts: [String] = ["Memory"]
        // Include a truncated content preview.
        let preview = memory.content.prefix(100)
        parts.append(String(preview))
        if let category = memory.category {
            parts.append("Category: \(category.capitalized)")
        }
        if let confidence = memory.confidenceLabel {
            parts.append("Confidence: \(confidence)")
        }
        parts.append(memory.isVerified ? "Verified" : "Not verified")
        return parts.joined(separator: ", ")
    }
}

// MARK: - Memory Detail

private struct MemoryDetailView: View {
    let memory: MemoryEntry
    let onToggleVerify: () -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Content
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Content")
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
                            detailRow(label: "Category", value: category.capitalized)
                        }
                        if let source = memory.source {
                            detailRow(label: "Source", value: source)
                        }
                        if let confidence = memory.confidenceLabel {
                            detailRow(label: "Confidence", value: confidence)
                        }
                        if let date = memory.createdDate {
                            detailRow(label: "Created", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let date = memory.updatedDate {
                            detailRow(label: "Updated", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        detailRow(label: "Verified", value: memory.isVerified ? "Yes" : "No")
                    }

                    if let tags = memory.tags, !tags.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tags")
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
                            Image(systemName: memory.isVerified ? "xmark.seal" : "checkmark.seal.fill")
                            Text(memory.isVerified ? "Revoke Verification" : "Mark as Verified")
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .frame(minHeight: 44) // Bug C.1: minimum touch target
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(memory.isVerified ? .red : .green)
                    .accessibilityLabel(memory.isVerified ? "Revoke verification" : "Mark as verified")
                    .accessibilityHint(memory.isVerified
                        ? "Removes human verification from this memory"
                        : "Marks this memory as human-verified")
                }
                .padding(20)
            }
            .navigationTitle("Memory Detail")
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
