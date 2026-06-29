//
//  MessageBubbleView.swift
//  Synapse Chat
//
//  Renders a single chat message bubble. Handles:
//  - Different alignment / colors for human vs. agent
//  - Optional quoted reply block
//  - Optional file attachment list
//  - Timestamp footer
//  - Tap / long-press to set the message as the reply target
//

import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct MessageBubbleView: View {

    let message: ChatMessage
    var onReply: ((ChatMessage) -> Void)? = nil
    var onOpenFile: ((ChatFile) -> Void)? = nil

    /// Cached short-time formatter. `DateFormatter` allocation is one of
    /// the most expensive Foundation operations (~100µs per instance),
    /// and `MessageBubbleView` is recreated for every row in the
    /// `LazyVStack`. Sharing a single `static let` across all rows
    /// eliminates per-render allocation and the associated scroll jank
    /// in long conversations.
    ///
    /// `nonisolated(unsafe)` is required because `DateFormatter` is
    /// mutable and not `Sendable`. Reads from multiple main-actor
    /// contexts are safe because the formatter is configured once at
    /// first access and never mutated afterwards. (Apple's own SwiftUI
    /// examples use the same pattern.)
    nonisolated(unsafe) private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private var isHuman: Bool {
        // Case-insensitive AND whitespace-trimming comparison so
        // server-side variants like "Human", "HUMAN", or even
        // " human " (defensive against any future capitalisation /
        // serialisation drift) still render on the right. Mirrors the
        // comparison used in `replyQuoteView` and
        // `accessibilityLabel(for:)` below.
        message.role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "human"
    }

    private var timestamp: String {
        let date = Date(timeIntervalSince1970: TimeInterval(message.created_at))
        return Self.timeFormatter.string(from: date)
    }

    /// True when the bubble body (the colored rounded rectangle) should
    /// be rendered. We only render it when there's actual content to
    /// show — either text or at least one file attachment. Previously,
    /// a message with empty `content` and no files still rendered an
    /// empty colored rectangle (padding + background + clipShape on an
    /// empty `VStack`), which looked like a stray UI artifact.
    private var hasBubbleContent: Bool {
        message.hasVisibleContent
    }

    var body: some View {
        HStack {
            if isHuman {
                Spacer(minLength: 0)
            }
            VStack(alignment: isHuman ? .trailing : .leading, spacing: 4) {

                // Reply quote (if this message is a reply)
                if let quoted = message.quoted_content, !quoted.isEmpty {
                    replyQuoteView(quoted: quoted, role: message.quoted_role ?? "")
                }

                // Bubble body
                //
                // Only rendered when the message carries text or file
                // attachments. A message that has only a quoted block
                // (e.g. its parent was deleted but the reply pointer is
                // still set) would otherwise show up as an empty colored
                // rectangle.
                if hasBubbleContent {
                    VStack(alignment: .leading, spacing: 8) {
                        if !message.content.isEmpty {
                            Text(message.content)
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        if let files = message.files, !files.isEmpty {
                            fileListView(files: files)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(bubbleBackground)
                    .foregroundColor(bubbleForeground)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                // Meta line (sender · timestamp)
                //
                // Uses `message.from_you` / `message.from_ai` ("From you" /
                // "From AI") to label the SENDER of this message. The
                // previous code reused `reply.you` / `reply.ai` ("Replying
                // to You" / "Replying to AI"), which is a reply-context
                // label and read as nonsense here — "Replying to You · 5:30 PM".
                // The reply-context keys are still used in `replyQuoteView`
                // below, where they belong.
                HStack(spacing: 4) {
                    Text(NSLocalizedString(isHuman ? "message.from_you" : "message.from_ai", comment: ""))
                        .fontWeight(.medium)
                    Text("·")
                    Text(timestamp)
                    if onReply != nil {
                        Text("·")
                        Button {
                            onReply?(message)
                        } label: {
                            Image(systemName: "arrowshape.turn.up.left")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(NSLocalizedString("message.reply_hint", comment: ""))
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
            if !isHuman {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.4) {
            if let onReply = onReply {
                onReply(message)
            }
        }
        // Bug J13.1: Context menu for long-press / right-click on a
        // message bubble. Provides "Reply" and "Copy Text" actions,
        // making the available operations discoverable (the old
        // long-press gesture was a hidden shortcut with no visual
        // affordance). On iOS the context menu's context interaction
        // takes precedence over `.onLongPressGesture`, so the menu
        // appears on long-press; on macOS it appears on right-click.
        // The `.onLongPressGesture` above is retained as a fallback
        // for environments where the context menu isn't available.
        .contextMenu {
            if let onReply = onReply {
                Button {
                    onReply(message)
                } label: {
                    Label(LocalizedStringKey("message.context_menu.reply"), systemImage: "arrowshape.turn.up.left")
                }
            }
            if Self.canCopyText(for: message) {
                Button {
                    Self.copyToClipboard(message.content)
                } label: {
                    Label(LocalizedStringKey("message.context_menu.copy_text"), systemImage: "doc.on.doc")
                }
            }
        }
        // Bug C.6: Mark the bubble as an accessibility container so
        // VoiceOver announces the combined label (sender + content +
        // timestamp + attachments) when the user first lands on it, then
        // navigates through the individual children (reply quote,
        // content, files, meta line, reply button) as separate elements.
        // `.contain` (not `.combine`) is intentional: it preserves the
        // reply button as a separately actionable element while still
        // exposing the combined label as the container's headline.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(bubbleAccessibilityLabel)
        .accessibilityHint(NSLocalizedString("message.long_press_hint", comment: ""))
    }

    // MARK: - Bubble styling

    private var bubbleBackground: Color {
        if isHuman {
            // Brand-ish blue (#7c9cff) — kept on the cooler side, not pure blue.
            return Color(red: 0.49, green: 0.61, blue: 1.0)
        } else {
            return Color.appTertiaryBackground
        }
    }

    private var bubbleForeground: Color {
        if isHuman {
            return Color(red: 0.04, green: 0.05, blue: 0.06) // #0a0c10
        } else {
            return Color.primary
        }
    }

    // MARK: - Accessibility

    /// Combined accessibility label for the entire message bubble.
    /// Reads: "From <sender>, <content>, <timestamp>[, <N> attachments]".
    ///
    /// Delegates to the `internal static` builder `accessibilityLabel(for:)`
    /// so the label composition can be unit-tested without rendering the
    /// view — see `LoginRegisterReviewTests`.
    private var bubbleAccessibilityLabel: String {
        Self.accessibilityLabel(for: message)
    }

    /// Static, side-effect-free builder for the bubble's accessibility
    /// label. Extracted from the instance property so tests can verify
    /// the label composition (sender + content + timestamp + attachment
    /// count) without having to host the SwiftUI view.
    static func accessibilityLabel(for message: ChatMessage) -> String {
        // Trim + lowercase for the same reason as `isHuman` above —
        // defensive against server-side capitalisation / whitespace drift.
        let isHuman = message.role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "human"
        let date = Date(timeIntervalSince1970: TimeInterval(message.created_at))
        let timestamp = timeFormatter.string(from: date)

        var parts: [String] = []
        parts.append(NSLocalizedString(isHuman ? "message.from_you" : "message.from_ai", comment: ""))
        if !message.content.isEmpty {
            parts.append(message.content)
        }
        parts.append(timestamp)
        if let files = message.files, !files.isEmpty {
            if files.count == 1 {
                parts.append(NSLocalizedString("message.one_attachment", comment: ""))
            } else {
                parts.append(String(format: NSLocalizedString("message.attachments_format", comment: ""), files.count))
            }
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Reply quote

    @ViewBuilder
    private func replyQuoteView(quoted: String, role: String) -> some View {
        // Trim + lowercase for consistency with `isHuman` and
        // `accessibilityLabel(for:)` — the quoted role comes from the
        // same backend and is subject to the same drift risk.
        let senderLabel = role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "human" ? NSLocalizedString("reply.you", comment: "") : NSLocalizedString("reply.ai", comment: "")
        HStack(alignment: .top, spacing: 6) {
            Rectangle()
                .fill(Color.secondary.opacity(0.6))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(senderLabel)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondary)
                Text(quoted)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(3)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .frame(maxWidth: 240, alignment: .leading)
    }

    // MARK: - Files

    @ViewBuilder
    private func fileListView(files: [ChatFile]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(files) { file in
                Button {
                    onOpenFile?(file)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: file.systemImageName)
                            .font(.body)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.filename)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(file.formattedSize)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isHuman
                            ? Color.white.opacity(0.18)
                            : Color.primary.opacity(0.06)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: NSLocalizedString("message.accessibility.open_file_format", comment: ""), file.filename))
            }
        }
    }

    // MARK: - Context menu helpers (Bug J13.1)

    /// Returns `true` when the "Copy Text" context-menu action should
    /// be available for `message`. The action is hidden for messages
    /// with empty content (e.g. file-only messages) because copying
    /// an empty string to the clipboard is pointless and would
    /// confuse the user.
    ///
    /// Extracted as a static, pure function so the logic can be
    /// unit-tested without rendering the SwiftUI view.
    static func canCopyText(for message: ChatMessage) -> Bool {
        !message.content.isEmpty
    }

    /// Copies `text` to the system clipboard. Cross-platform:
    /// `UIPasteboard` on iOS, `NSPasteboard` on macOS.
    ///
    /// Extracted as a static method so the clipboard write can be
    /// unit-tested (the clipboard is a process-wide singleton, so the
    /// test verifies the pasteboard contents after the call).
    static func copyToClipboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

// MARK: - Previews

#if DEBUG
struct MessageBubbleView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            MessageBubbleView(
                message: ChatMessage(
                    id: 1,
                    role: "human",
                    content: "Hello! Can you summarize the latest changes?",
                    created_at: Int(Date().timeIntervalSince1970),
                    read_at: nil,
                    reply_to_id: nil,
                    quoted_content: nil,
                    quoted_role: nil,
                    files: nil
                )
            )
            .previewDisplayName("Human")

            MessageBubbleView(
                message: ChatMessage(
                    id: 2,
                    role: "agent",
                    content: "Sure thing — here's a quick recap.",
                    created_at: Int(Date().timeIntervalSince1970),
                    read_at: nil,
                    reply_to_id: 1,
                    quoted_content: "Hello! Can you summarize the latest changes?",
                    quoted_role: "human",
                    files: nil
                )
            )
            .previewDisplayName("Agent (with reply)")
        }
        .background(Color.appBackground)
        .previewLayout(.sizeThatFits)
    }
}
#endif
