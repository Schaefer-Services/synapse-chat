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

import SwiftUI

struct MindManagementView: View {

    @EnvironmentObject private var auth: AuthManager

    @State private var minds: [Mind] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var showingCreateSheet = false
    @State private var mindToDelete: Mind?
    @State private var showingDeleteConfirm = false
    @State private var copiedKeyId: String?

    private let api = SynapseAPI.shared

    var body: some View {
        NavigationView {
            Group {
                if isLoading && minds.isEmpty {
                    loadingState
                } else if let error = error {
                    errorState(error)
                } else if minds.isEmpty {
                    emptyState
                } else {
                    mindList
                }
            }
            .navigationTitle("Minds")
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
                    .accessibilityLabel("Create new Mind")
                }
                ToolbarItem(placement: .navigation) {
                    Button {
                        Task { await loadMinds() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("Refresh Minds")
                }
            }
            .refreshable {
                await loadMinds()
            }
            .task {
                await loadMinds()
            }
            .alert("Error", isPresented: Binding(
                get: { error != nil },
                set: { if !$0 { error = nil } }
            ), actions: {
                Button("OK", role: .cancel) { }
            }, message: {
                Text(error ?? "")
            })
            .sheet(isPresented: $showingCreateSheet) {
                CreateMindView { newMind in
                    minds.append(newMind)
                    minds.sort(by: { (($0.created_at ?? 0) > ($1.created_at ?? 0)) })
                }
            }
            .alert("Delete Mind?", isPresented: $showingDeleteConfirm) {
                Button("Cancel", role: .cancel) { }
                Button("Delete", role: .destructive) {
                    if let mind = mindToDelete {
                        Task { await deleteMind(mind) }
                    }
                }
            } message: {
                if let mind = mindToDelete {
                    Text("Delete \"\(mind.name)\"? This permanently removes the Mind and ALL its memories. This cannot be undone.")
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
            Text("Loading Minds…")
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
            Text("Could not load Minds")
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Retry") {
                Task { await loadMinds() }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            Text("No Minds yet")
                .font(.headline)
            Text("A Mind is an AI brain that stores memories. Create one to start using the Memory Browser.")
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                showingCreateSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("Create your first Mind")
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mindList: some View {
        List {
            ForEach(minds) { mind in
                MindRowView(
                    mind: mind,
                    isCopied: copiedKeyId == mind.id,
                    onCopyKey: { copyKey(mind) },
                    onSetKey: { setKey(mind) },
                    onDelete: {
                        mindToDelete = mind
                        showingDeleteConfirm = true
                    }
                )
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Actions

    private func loadMinds() async {
        isLoading = true
        error = nil
        do {
            minds = try await api.listMinds()
            minds.sort(by: { (($0.created_at ?? 0) > ($1.created_at ?? 0)) })
        } catch let apiError as SynapseAPIError {
            error = apiError.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func deleteMind(_ mind: Mind) async {
        do {
            try await api.deleteMind(id: mind.id)
            minds.removeAll(where: { $0.id == mind.id })
            // If the deleted mind's key was the active one, clear it.
            if api.mindKey == mind.mind_key {
                api.setMindKey("")
            }
        } catch let apiError as SynapseAPIError {
            self.error = apiError.errorDescription
        } catch {
            self.error = error.localizedDescription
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
    private func setKey(_ mind: Mind) {
        guard let key = mind.mind_key, !key.isEmpty else { return }
        api.setMindKey(key)
        error = nil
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

// MARK: - Mind Row

private struct MindRowView: View {
    let mind: Mind
    let isCopied: Bool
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
                    Text(mind.name)
                        .font(.headline)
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
                    Text("Created \(created.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2)
                }
                .foregroundColor(.secondary)
                .accessibilityLabel("Created on \(created.formatted(date: .abbreviated, time: .shortened))")
            }

            // Action buttons
            HStack(spacing: 12) {
                if mind.hasMindKey {
                    Button {
                        onSetKey()
                    } label: {
                        Label(isCopied ? "Set as active ✓" : "Use this Mind", systemImage: "checkmark.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onCopyKey()
                    } label: {
                        Label("Copy Key", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Text("Key not available — set manually in Settings")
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
                .accessibilityLabel("Delete Mind \(mind.name)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(mindRowAccessibilityLabel)
    }

    private var mindRowAccessibilityLabel: String {
        var parts: [String] = ["Mind: \(mind.name)"]
        if let desc = mind.description, !desc.isEmpty {
            parts.append("Description: \(desc)")
        }
        if mind.hasMindKey {
            parts.append("Mind Key available")
        } else {
            parts.append("Mind Key not available")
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

    let onCreated: (Mind) -> Void

    private let api = SynapseAPI.shared

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Mind Details")) {
                    TextField("Name (required)", text: $name)
                        .accessibilityLabel("Mind name")
                        .accessibilityHint("A name for your new AI brain")

                    // Note: TextField with axis: .vertical is iOS 16+.
                    // The app targets iOS 15+, so we use a standard
                    // single-line TextField for the description instead.
                    TextField("Description (optional)", text: $description)
                        .accessibilityLabel("Mind description")
                        .accessibilityHint("Optional description of what this Mind is for")
                }

                if let mind = createdMind {
                    Section(header: Text("Mind Key")) {
                        Text("Your Mind Key has been created. Copy it now — you won't be able to see it again after closing this screen.")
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
                            }

                            Button {
                                #if os(iOS)
                                UIPasteboard.general.string = key
                                #elseif os(macOS)
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(key, forType: .string)
                                #endif
                            } label: {
                                Label("Copy to Clipboard", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                api.setMindKey(key)
                                dismiss()
                            } label: {
                                Label("Use this Mind & Close", systemImage: "checkmark.circle.fill")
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
                    }
                }
            }
            .navigationTitle("Create Mind")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Cancel") {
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
                            Text("Create")
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating || createdMind != nil)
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
