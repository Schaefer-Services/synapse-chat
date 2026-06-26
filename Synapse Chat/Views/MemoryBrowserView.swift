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

    private let api = SynapseAPI()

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
                Task {
                    if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                        await loadMemories()
                    } else {
                        await searchMemories(query: newValue)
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
        do {
            if memory.isVerified {
                _ = try await api.unverifyMemory(id: memory.id)
            } else {
                _ = try await api.verifyMemory(id: memory.id)
            }
            // Reload to reflect the change.
            if searchText.isEmpty {
                await loadMemories()
            } else {
                await searchMemories(query: searchText)
            }
        } catch let apiError as SynapseAPIError {
            self.error = apiError.errorDescription
        } catch {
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
            }
        }
        .padding(.vertical, 4)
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
                            FlowLayout(spacing: 6) {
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
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(memory.isVerified ? .red : .green)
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

// MARK: - FlowLayout (for tags)

/// A simple flow layout that wraps items to the next line when they
/// don't fit. Used for displaying tags in the memory detail view.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var width: CGFloat = 0
        var height: CGFloat = 0
        var lineWidth: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if lineWidth + size.width > maxWidth && lineWidth > 0 {
                width = max(width, lineWidth)
                height += lineHeight + spacing
                lineWidth = size.width
                lineHeight = size.height
            } else {
                lineWidth += size.width + spacing
                lineHeight = max(lineHeight, size.height)
            }
        }
        width = max(width, lineWidth)
        height += lineHeight
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxX = bounds.maxX
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxX && x > bounds.minX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
