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

    private var isHuman: Bool {
        message.role.lowercased() == "human"
    }

    private var timestamp: String {
        let date = Date(timeIntervalSince1970: TimeInterval(message.created_at))
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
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
                        .accessibilityLabel("Reply to this message")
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
                        Image(systemName: fileIcon(for: file.mime_type))
                            .font(.body)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.filename)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(humanReadableSize(file.file_size))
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
                .accessibilityLabel("Open file \(file.filename)")
            }
        }
    }

    // MARK: - Helpers

    private func fileIcon(for mime: String) -> String {
        if mime.isEmpty { return "doc" }
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("video/") { return "film" }
        if mime.hasPrefix("audio/") { return "music.note" }
        if mime.contains("pdf") { return "book" }
        if mime.contains("zip") || mime.contains("compressed") { return "archivebox" }
        if mime.contains("json") || mime.contains("text") { return "doc.text" }
        if mime.contains("html") { return "globe" }
        return "doc"
    }

    private func humanReadableSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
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
