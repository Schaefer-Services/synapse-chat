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

    /// True when the user is currently scrolled to (or near) the bottom of
    /// the chat history. Used by `compatibleOnChange(of: viewModel.messages.count)`
    /// to decide whether to auto-scroll on a new message.
    ///
    /// **Bug fix:** Previously, every change to `messages.count` triggered
    /// `scrollToBottom`, which yanked the user back to the newest message
    /// even if they had scrolled up to read older ones. Now we only
    /// auto-scroll when `isPinnedToBottom` is `true`. The flag is updated
    /// by `onPreferenceChange(BottomAnchorYPreferenceKey.self)` based on
    /// the bottom anchor's position relative to the visible viewport.
    ///
    /// User-initiated sends force this to `true` (see `sendCurrentDraft`)
    /// so the just-sent message and the agent's reply are always visible.
    @State private var isPinnedToBottom: Bool = true
    /// Cached height of the scroll view's visible viewport. Updated via
    /// `onPreferenceChange(ScrollViewHeightPreferenceKey.self)`. Used to
    /// compute `isPinnedToBottom` from the bottom anchor's Y position.
    @State private var scrollViewHeight: CGFloat = 0

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Bug J10.5: Offline banner. Shown when the poll loop
                // detects a transport-level failure (offline, DNS, TLS,
                // timeout). Non-blocking — sits above the messages list
                // so the user can still read existing history and
                // scroll. Disappears automatically the moment a poll
                // succeeds (see `ChatViewModel.pollForNewMessages`).
                if viewModel.isOffline {
                    offlineBanner
                }
                messagesList
                Divider()
                replyPreviewBar
                inputBar
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.isOffline)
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
                    // Anchoring helper for autoscroll. Also reports its
                    // Y position in the `chatScroll` coordinate space so
                    // we can detect when the user has scrolled away from
                    // the bottom (and suppress auto-scroll in that case).
                    Color.clear
                        .frame(height: 1)
                        .id("bottomAnchor")
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: BottomAnchorYPreferenceKey.self,
                                    value: geo.frame(in: .named("chatScroll")).maxY
                                )
                            }
                        )
                }
                .padding(.vertical, 8)
                // Give the bottom anchor a little extra room so the last
                // bubble isn't flush against the input bar divider.
                .padding(.bottom, 4)
            }
            // Named coordinate space so the bottom anchor's GeometryReader
            // can report its position relative to the scroll view's visible
            // viewport.
            .coordinateSpace(name: "chatScroll")
            .background(
                GeometryReader { geo in
                    // Track the scroll view's visible height. Combined
                    // with the bottom anchor's Y, this lets us compute
                    // whether the user is "pinned to bottom".
                    Color.clear.preference(
                        key: ScrollViewHeightPreferenceKey.self,
                        value: geo.size.height
                    )
                }
            )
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
            .onPreferenceChange(BottomAnchorYPreferenceKey.self) { bottomY in
                // Don't evaluate pinned state until the scroll view's
                // height has been measured. Before the first layout pass,
                // `scrollViewHeight` is 0 and the comparison would always
                // produce `pinned = (bottomY <= 100)` — which is wrong for
                // any content taller than 100pt. Keeping the initial
                // `isPinnedToBottom = true` ensures the first auto-scroll
                // (on initial history load) fires correctly.
                guard scrollViewHeight > 0 else { return }
                // The bottom anchor's maxY in the chatScroll coordinate
                // space equals the scroll view's visible height when the
                // user is at the very bottom. When they've scrolled up,
                // it's larger than the visible height. We use a 100 pt
                // threshold so minor scroll drift (e.g. from keyboard
                // animations) doesn't disable auto-scroll.
                let pinned = bottomY <= scrollViewHeight + 100
                // Only update @State when the value actually changes —
                // this fires on every scroll frame, and SwiftUI's
                // diffing won't optimise away same-value writes for
                // @State the way it does for @Binding.
                if pinned != isPinnedToBottom {
                    isPinnedToBottom = pinned
                }
            }
            .onPreferenceChange(ScrollViewHeightPreferenceKey.self) { height in
                if height != scrollViewHeight {
                    scrollViewHeight = height
                }
            }
            .refreshable {
                await viewModel.loadHistory()
            }
            .compatibleOnChange(of: viewModel.messages.count) {
                // Only auto-scroll if the user is pinned to the bottom.
                // If they've scrolled up to read older messages, don't
                // yank them back down — they'll see a "new messages"
                // affordance in a future iteration (or they can scroll
                // down manually).
                if isPinnedToBottom {
                    scrollToBottom(proxy: proxy)
                }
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
            // Bug J6.4: Distinguish "uploading a file" from "waiting
            // for the agent's text reply". Both previously showed
            // "Synapse is thinking…" — misleading during a multi-MB
            // upload. The ViewModel now flips `isUploading = true`
            // for the multipart request path; we read it here to
            // switch the label.
            Text(viewModel.isUploading
                ? NSLocalizedString("chat.uploading", comment: "")
                : NSLocalizedString("chat.thinking", comment: ""))
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(viewModel.isUploading
            ? NSLocalizedString("chat.uploading", comment: "")
            : NSLocalizedString("chat.accessibility.ai_thinking", comment: ""))
    }

    /// Bug J10.6: Non-blocking banner shown when the poll loop detects
    /// a transport-level network failure. Sits at the top of the chat
    /// (below the navigation bar) so the user understands why new
    /// messages aren't arriving — instead of assuming the app is
    /// broken. Auto-dismisses when the next poll succeeds (the
    /// ViewModel clears `isOffline = false`).
    ///
    /// Tapping the banner triggers an immediate `loadHistory()` so the
    /// user can manually retry after toggling airplane mode / Wi-Fi.
    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.callout)
                .accessibilityHidden(true)
            Text(LocalizedStringKey("chat.offline_banner"))
                .font(.caption)
            Spacer(minLength: 0)
            Button {
                Task { await viewModel.loadHistory() }
            } label: {
                Text(LocalizedStringKey("common.retry"))
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityHint(NSLocalizedString("chat.accessibility.retry_offline_hint", comment: ""))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.15))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(NSLocalizedString("chat.offline_banner", comment: ""))
        .transition(.move(edge: .top).combined(with: .opacity))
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
        // Bug J6.5 / J10.4: Capture the draft and pending files BEFORE
        // the send, and only clear them on SUCCESS. Previously the
        // draft and file chips were wiped the moment the user tapped
        // Send — a network failure (offline, 5xx, expired JWT) would
        // lose the user's typed text and selected attachments with no
        // way to recover short of re-typing and re-attaching.
        //
        // We DO optimistically clear the input field so the user gets
        // immediate visual feedback that the Send tap registered, then
        // restore on failure. This matches iMessage/WhatsApp behaviour
        // where a failed send shows the message with a "tap to retry"
        // affordance — we restore to the input field instead because
        // implementing per-message retry UI is a larger change.
        //
        // The reply context is captured/restored separately inside
        // `ChatViewModel.sendMessage` / `sendFiles` (see the
        // `capturedReplyTo` logic there).
        isPinnedToBottom = true
        // Optimistically clear so the UI feels responsive.
        draftText = ""
        pendingFiles = []

        let success: Bool
        if files.isEmpty {
            success = await viewModel.sendMessage(text)
        } else {
            success = await viewModel.sendFiles(text, files)
        }

        if !success {
            // Restore the draft and pending files so the user can
            // retry by tapping Send again. The ViewModel has already
            // surfaced the error via `viewModel.error` (which drives
            // the existing alert) and restored `replyTo`.
            draftText = text
            pendingFiles = files
            // Re-focus the input so the user can immediately edit
            // and retry — without this they'd have to tap the field
            // manually after the error alert dismisses.
            inputIsFocused = true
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

// MARK: - Scroll-position preference keys

/// Reports the bottom anchor's `maxY` in the `chatScroll` coordinate
/// space. Used together with `ScrollViewHeightPreferenceKey` to detect
/// whether the user is currently scrolled to (or near) the bottom of the
/// chat list — which in turn decides whether auto-scroll on new messages
/// fires.
///
/// `defaultValue` is `+infinity` so that before the first layout pass the
/// `reduce` function doesn't accidentally report a pinned-to-bottom state.
private struct BottomAnchorYPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = min(value, nextValue())
    }
}

/// Reports the scroll view's visible viewport height. See
/// `BottomAnchorYPreferenceKey` for usage.
private struct ScrollViewHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - onChange compatibility shim

/// `onChange(of:perform:)` was deprecated in macOS 14.0 / iOS 17.0 in favour
/// of the two-parameter `onChange(of:initial:_:)` action. This helper picks
/// the right form at runtime so the codebase compiles cleanly on both
/// macOS 15+ (where the new API is mandatory) and iOS 15-16 (where only the
/// deprecated form is available). The action closure takes no parameters
/// because every call site only needs the "something changed" signal — the
/// new values are read from the observed property directly.
///
/// Marked `internal` (not `private`) so other views in the module — notably
/// `ContentView` — can reuse the same shim without duplicating it.
extension View {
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
