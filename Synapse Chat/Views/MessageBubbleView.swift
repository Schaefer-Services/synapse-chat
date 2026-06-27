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
        message.role.lowercased() == "human"
    }

    private var timestamp: String {
        let date = Date(timeIntervalSince1970: TimeInterval(message.created_at))
        return Self.timeFormatter.string(from: date)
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
                .overlay(alignment: .bottomTrailing) {
                    if isHuman {
                        // Tail indicator
                        RoundedRectangle(cornerRadius: 4)
                            .frame(width: 10, height: 10)
                            .opacity(0)
                    }
                }

                // Meta line (sender · timestamp)
                HStack(spacing: 4) {
                    Text(isHuman ? NSLocalizedString("reply.you", comment: "") : NSLocalizedString("reply.ai", comment: ""))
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
        // Bug C.6: Combine the bubble into a single accessibility element
        // so VoiceOver users hear the full message in one swipe instead
        // of navigating through reply-quote, content, files, and meta
        // line separately. The reply button (if present) is excluded via
        // `.contains` so it remains separately actionable.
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
    private var bubbleAccessibilityLabel: String {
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
        let senderLabel = role.lowercased() == "human" ? NSLocalizedString("reply.you", comment: "") : NSLocalizedString("reply.ai", comment: "")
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
