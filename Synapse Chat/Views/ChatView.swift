//
//  ChatView.swift
//  Synapse Chat
//
//  Main chat screen. Shows:
//  - Navigation toolbar with brand, status LED and last-seen text
//  - ScrollViewReader + LazyVStack of message bubbles
//  - Reply-preview bar above the input (when replyTo is set)
//  - Input bar with TextField + attach + send buttons
//  - Pull-to-refresh, auto-scroll to newest message
//

import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {

    @StateObject private var viewModel = ChatViewModel()

    @State private var draftText: String = ""
    @State private var isShowingFilePicker = false
    @State private var pendingFiles: [URL] = []
    @State private var isShowingSettings = false
    @FocusState private var inputIsFocused: Bool

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                messagesList
                Divider()
                replyPreviewBar
                inputBar
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // Leading slot: settings gear (replaces the old Settings tab).
                ToolbarItem(placement: .navigation) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(NSLocalizedString("chat.accessibility.settings", comment: ""))
                    .accessibilityIdentifier("chat.settings")
                }
                ToolbarItem(placement: .principal) {
                    headerView
                }
                // `.navigationBarTrailing` is iOS-only; `.primaryAction`
                // is the cross-platform equivalent (available iOS 14+
                // and macOS 11+) and renders in the trailing slot of the
                // navigation bar on iOS just like `.navigationBarTrailing`.
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await viewModel.loadHistory() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(NSLocalizedString("chat.refresh", comment: ""))
                    .disabled(viewModel.isLoading)
                }
            }
            .background(Color.appBackground)
        }
        .overlay {
            if let downloading = viewModel.downloadingFile {
                FileDownloadOverlay(filename: downloading.filename)
            }
        }
        #if os(iOS)
        .navigationViewStyle(.stack)
        #endif
        .task {
            await viewModel.loadHistory()
            viewModel.startPolling()
        }
        .onDisappear {
            viewModel.stopPolling()
        }
        // Bug E.5: Track foreground/background state for adaptive polling.
        // When the app moves to the background, the poll interval increases
        // from 3s/10s to 30s to save battery. When it returns to the
        // foreground, the interval drops back and an immediate poll fires
        // to catch up on missed messages.
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            viewModel.setForegrounded(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            viewModel.setForegrounded(true)
        }
        #endif
        // Bug B.3: Observe push-notification taps to refresh the chat
        // and show the latest reply. Posted by PushManager when the user
        // taps a notification (not the inline-reply action).
        .onReceive(NotificationCenter.default.publisher(for: .synapsePushTapped)) { _ in
            Task {
                await viewModel.loadHistory()
            }
        }
        .alert(LocalizedStringKey("common.error"), isPresented: Binding(
            get: { viewModel.error != nil },
            set: { if !$0 { viewModel.error = nil } }
        ), actions: {
            Button(LocalizedStringKey("common.ok"), role: .cancel) { }
        }, message: {
            Text(viewModel.error ?? "")
        })
        // Settings is presented as a sheet from the gear button in the
        // navigation bar (replaces the former second tab).
        .sheet(isPresented: $isShowingSettings) {
            SettingsView()
        }
        // File preview sheet (QuickLook on iOS / open-in-default-app on
        // macOS). Presented after `openFile` finishes downloading.
        .sheet(item: $viewModel.previewItem) { item in
            FilePreviewView(fileURL: item.url, isPresented: Binding(
                get: { viewModel.previewItem != nil },
                set: { if !$0 { viewModel.previewItem = nil } }
            ))
        }
    }

    // MARK: - Header (status LED + last seen)

    private var headerView: some View {
        HStack(spacing: 6) {
            Image(systemName: "brain.head.profile")
                .font(.headline)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(LocalizedStringKey("app.name"))
                        .fontWeight(.bold)
                }
                .font(.subheadline)
                HStack(spacing: 4) {
                    StatusLEDView(status: viewModel.chatStatus, size: 7)
                        .accessibilityIdentifier("chat.status.led")
                    Text(lastSeenText)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        // Bug C.8: Combine the header into one accessibility element so
        // VoiceOver reads "Synapse Chat, <status>, last seen <time>" in
        // a single swipe instead of four separate elements.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headerAccessibilityLabel)
        .accessibilityAddTraits(.isHeader)
    }

    /// Combined accessibility label for the chat header.
    private var headerAccessibilityLabel: String {
        var parts: [String] = [NSLocalizedString("app.name", comment: "")]
        if let status = viewModel.chatStatus {
            parts.append(status.status)  // "online" / "idle" / "offline"
        }
        parts.append(lastSeenText)
        return parts.joined(separator: ", ")
    }

    private var lastSeenText: String {
        guard let status = viewModel.chatStatus else {
            return NSLocalizedString("chat.last_seen_never", comment: "")
        }
        if status.text.isEmpty {
            return NSLocalizedString("chat.last_seen_never", comment: "")
        }
        return String(format: NSLocalizedString("chat.last_seen_format", comment: ""), status.text)
    }

    // MARK: - Messages list

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if viewModel.isLoading && viewModel.messages.isEmpty {
                        loadingPlaceholder
                    } else if viewModel.messages.isEmpty {
                        emptyState
                    } else {
                        ForEach(viewModel.messages) { message in
                            MessageBubbleView(
                                message: message,
                                onReply: { msg in viewModel.setReply(to: msg) },
                                onOpenFile: openFile
                            )
                            .id(message.id)
                            .accessibilityIdentifier("chat.message.\(message.id)")
                        }
                    }
                    if viewModel.isSending {
                        sendingIndicator
                    }
                    // Anchoring helper for autoscroll.
                    Color.clear
                        .frame(height: 1)
                        .id("bottomAnchor")
                }
                .padding(.vertical, 8)
                // Give the bottom anchor a little extra room so the last
                // bubble isn't flush against the input bar divider.
                .padding(.bottom, 4)
            }
            .background(Color.appBackground)
            // Tapping anywhere inside the messages list dismisses the
            // keyboard (replaces the iOS default "Done" button on the
            // keyboard accessory). `.interactively` lets the user drag
            // the keyboard down with the scroll gesture; `.immediately`
            // would be the simpler alternative but feels less polished.
            //
            // `.scrollDismissesKeyboard` is iOS 16+ only, so we use the
            // `compatibleScrollDismissesKeyboard` shim below — on iOS 15
            // only the `.onTapGesture` fallback fires.
            .compatibleScrollDismissesKeyboard()
            .onTapGesture {
                // Also dismiss when the user taps a non-interactive area
                // (e.g. empty space between messages) — scrollDismissesKeyboard
                // only fires on actual scroll drags.
                inputIsFocused = false
            }
            .refreshable {
                await viewModel.loadHistory()
            }
            .compatibleOnChange(of: viewModel.messages.count) {
                scrollToBottom(proxy: proxy)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        guard !viewModel.messages.isEmpty else { return }
        // Use a structured `Task { @MainActor in }` instead of
        // `DispatchQueue.main.async`. Under Swift 6 strict concurrency
        // the structured form is the idiomatic way to defer main-actor
        // work, and it cooperates with SwiftUI's lifecycle. The previous
        // `DispatchQueue.main.async` closure captured `proxy` by value,
        // which could become stale if the view was recreated in the
        // meantime; the Task form has the same capture semantics but is
        // at least non-idiomatic-rather-than-wrong.
        Task { @MainActor in
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("bottomAnchor", anchor: .bottom)
            }
        }
    }

    // MARK: - States

    private var loadingPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("chat.loading")
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var emptyState: some View {
        // Bug A2.2: Welcoming empty state with example prompts.
        // Previously showed a generic "No messages yet" with a static icon.
        // Now shows a larger brain icon, welcoming headline, helpful
        // subtitle, and three tappable example prompt chips that pre-fill
        // the input field.
        VStack(spacing: 16) {
            Image(systemName: "brain.head.profile")
                .font(.system(size: 56))
                .foregroundStyle(
                    LinearGradient(
                        colors: [.accentColor, .accentColor.opacity(0.6)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(LocalizedStringKey("chat.start_conversation"))
                    .font(.title2.bold())
                Text(LocalizedStringKey("chat.empty_prompts_hint"))
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            // Example prompt chips
            VStack(spacing: 10) {
                ForEach(examplePrompts, id: \.self) { prompt in
                    Button {
                        draftText = prompt
                        inputIsFocused = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.caption)
                                .foregroundColor(.accentColor)
                            Text(prompt)
                                .font(.callout)
                                .foregroundColor(.primary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.appSecondaryBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(format: NSLocalizedString("chat.accessibility.example_prompt_format", comment: ""), prompt))
                    .accessibilityHint(NSLocalizedString("chat.accessibility.example_prompt_hint", comment: ""))
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    /// Example prompts shown in the empty state. Tapping a chip fills
    /// the input field but doesn't auto-send, so the user can edit.
    private let examplePrompts: [String] = [
        NSLocalizedString("chat.prompt.1", comment: ""),
        NSLocalizedString("chat.prompt.2", comment: ""),
        NSLocalizedString("chat.prompt.3", comment: "")
    ]

    private var sendingIndicator: some View {
        HStack {
            TypingDotsView()
            Text("chat.thinking")
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    // MARK: - Reply preview bar

    @ViewBuilder
    private var replyPreviewBar: some View {
        if let replyTo = viewModel.replyTo {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(replyTo.role.lowercased() == "human" ? NSLocalizedString("reply.you", comment: "") : NSLocalizedString("reply.ai", comment: ""))
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .foregroundColor(.secondary)
                    Text(replyTo.content)
                        .font(.footnote)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                Button {
                    viewModel.cancelReply()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.secondary)
                }
                .accessibilityLabel(NSLocalizedString("chat.accessibility.cancel_reply", comment: ""))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.appSecondaryBackground)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - Input bar

    private var inputBar: some View {
        VStack(spacing: 0) {
            if !pendingFiles.isEmpty {
                pendingFilesBar
            }
            HStack(spacing: 8) {
                Button {
                    isShowingFilePicker = true
                } label: {
                    Image(systemName: "paperclip")
                        .font(.title3)
                        // Bug C.3: Ensure minimum 44pt touch target per
                        // Apple HIG. The icon itself is smaller, but the
                        // tappable area must meet the accessibility minimum.
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("chat.attach", comment: ""))
                .accessibilityHint(NSLocalizedString("chat.accessibility.attach_hint", comment: ""))
                .accessibilityValue(viewModel.isSending ? NSLocalizedString("chat.accessibility.attach_disabled", comment: "") : "")
                .disabled(viewModel.isSending)

                TextField(LocalizedStringKey("chat.placeholder"), text: $draftText)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.appSecondaryBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .focused($inputIsFocused)
                    // `.return` renders the classic ↩ Return key on the
                    // keyboard instead of the paper-plane icon that
                    // `.send` would show. We don't submit on Return —
                    // multi-line input on iOS uses Return for newlines,
                    // and the explicit Send button to the right of the
                    // field is the commit affordance.
                    .submitLabel(.return)
                    .onSubmit {
                        // On iOS, Return inserts a newline (because the
                        // field is multi-line aware via the default
                        // text field behaviour); onSubmit is still fired
                        // by hardware keyboards. We no-op here so the
                        // explicit Send button stays the single commit
                        // path on touch devices.
                    }
                    .accessibilityIdentifier("chat.input")

                Button {
                    Task { await sendCurrentDraft() }
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.title3)
                        .foregroundColor(canSend ? .white : .secondary)
                        // Bug C.1: 36pt → 44pt to meet Apple HIG minimum
                        // touch target. The icon is centered within the
                        // larger frame for visual balance.
                        .frame(width: 44, height: 44)
                        .background(canSend ? Color.accentColor : Color.appSecondaryBackground)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("chat.send", comment: ""))
                .accessibilityHint(NSLocalizedString("chat.accessibility.send_hint", comment: ""))
                .accessibilityValue(canSend ? "" : NSLocalizedString("chat.accessibility.send_disabled", comment: ""))
                .accessibilityIdentifier("chat.send")
                .disabled(!canSend)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color.appSecondaryBackground)
        #if os(iOS)
        .background(Color.appSecondaryBackground.ignoresSafeArea(.container, edges: .bottom))
        #endif
        .fileImporter(
            isPresented: $isShowingFilePicker,
            allowedContentTypes: [UTType.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                pendingFiles.append(contentsOf: urls)
            case .failure(let error):
                viewModel.error = error.localizedDescription
            }
        }
    }

    private var canSend: Bool {
        !viewModel.isSending && (!draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingFiles.isEmpty)
    }

    private var pendingFilesBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingFiles, id: \.self) { url in
                    HStack(spacing: 6) {
                        Image(systemName: "doc")
                            .font(.caption)
                        Text(url.lastPathComponent)
                            .font(.caption)
                            .lineLimit(1)
                        Button {
                            pendingFiles.removeAll { $0 == url }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: NSLocalizedString("chat.accessibility.remove_file_format", comment: ""), url.lastPathComponent))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Actions

    private func sendCurrentDraft() async {
        let text = draftText
        let files = pendingFiles
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty else {
            return
        }
        draftText = ""
        pendingFiles = []
        if files.isEmpty {
            await viewModel.sendMessage(text)
        } else {
            await viewModel.sendFiles(text, files)
        }
    }

    private func openFile(_ file: ChatFile) {
        // Delegates to the ViewModel, which owns the FileDownloadManager
        // and drives the `downloadingFile` / `previewItem` published
        // state. Kept as a thin wrapper so MessageBubbleView's
        // `onOpenFile` callback signature stays unchanged.
        viewModel.openFile(file)
    }
}

// MARK: - File download overlay

/// Semi-transparent overlay shown while a file attachment is being
/// downloaded for preview. Prevents interaction with the underlying
/// chat and gives immediate feedback that the tap was registered.
private struct FileDownloadOverlay: View {
    let filename: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text(String(format: NSLocalizedString("chat.opening_file_format", comment: ""), filename))
                    .font(.callout)
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(format: NSLocalizedString("chat.accessibility.downloading_file_format", comment: ""), filename))
    }
}

// MARK: - Typing indicator

private struct TypingDotsView: View {
    @State private var phase: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            // Bug C.2: When Reduce Motion is enabled, show a static
            // three-dot indicator without the perpetual animation.
            // This prevents discomfort for users with motion sensitivity.
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.leading, 12)
            .accessibilityLabel(NSLocalizedString("chat.accessibility.ai_thinking", comment: ""))
        } else {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 6, height: 6)
                        .scaleEffect(scale(for: i))
                        .animation(
                            .easeInOut(duration: 0.6)
                                .repeatForever()
                                .delay(Double(i) * 0.18),
                            value: phase
                        )
                }
            }
            .padding(.leading, 12)
            .onAppear { phase = 1 }
            .accessibilityLabel(NSLocalizedString("chat.accessibility.ai_thinking", comment: ""))
        }
    }

    private func scale(for index: Int) -> CGFloat {
        let offset = CGFloat(index) * 0.18
        return 0.6 + 0.4 * abs(sin((phase + offset) * .pi))
    }
}

// MARK: - Previews

#if DEBUG
struct ChatView_Previews: PreviewProvider {
    static var previews: some View {
        ChatView()
            .preferredColorScheme(.dark)
    }
}
#endif

// MARK: - onChange compatibility shim

/// `onChange(of:perform:)` was deprecated in macOS 14.0 / iOS 17.0 in favour
/// of the two-parameter `onChange(of:initial:_:)` action. This helper picks
/// the right form at runtime so the codebase compiles cleanly on both
/// macOS 15+ (where the new API is mandatory) and iOS 15-16 (where only the
/// deprecated form is available). The action closure takes no parameters
/// because every call site in this file only needs the "something changed"
/// signal — the new values are read from the observed property directly.
private extension View {
    @ViewBuilder
    func compatibleOnChange<V: Equatable>(of value: V, perform action: @escaping () -> Void) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            self.onChange(of: value) { _, _ in action() }
        } else {
            self.onChange(of: value, perform: { _ in action() })
        }
    }
}

// MARK: - scrollDismissesKeyboard compatibility shim

/// `ScrollView.scrollDismissesKeyboard(_:)` is iOS 16.0+ / macOS 13.0+
/// only. The project targets iOS 15.0+, so we need a runtime guard.
///
/// On iOS 16+ this applies `.scrollDismissesKeyboard(.interactively)`
/// which lets the user drag the keyboard down with the scroll gesture.
/// On iOS 15 it is a no-op — the `.onTapGesture { inputIsFocused = false }`
/// fallback elsewhere on the scroll view handles tap-to-dismiss.
///
/// The macOS branch is a no-op because macOS doesn't have a software
/// keyboard to dismiss.
private extension View {
    @ViewBuilder
    func compatibleScrollDismissesKeyboard() -> some View {
        #if os(iOS)
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
