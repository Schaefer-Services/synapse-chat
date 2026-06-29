//
//  ChatFile.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Metadata for a file attached to a chat message.
//  Returned alongside ChatMessage by GET /chat/history
//  and by GET /chat/files/:messageId.
//
//  Note: the actual binary blob lives at GET /chat/file/:id
//  and is fetched separately via `SynapseAPI.downloadFile(id:)`.
//
//  Marked `nonisolated struct` to opt out of MainActor default
//  isolation — see `UserInfo.swift` for the rationale.
//

import Foundation

nonisolated struct ChatFile: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let message_id: Int
    let filename: String
    let mime_type: String
    let file_size: Int

    // MARK: - Convenience

    /// Human-readable file size, e.g. "1.2 KB", "3.4 MB", "2.0 GB".
    ///
    /// Defensive handling:
    ///   - Negative `file_size` is clamped to 0. The backend should
    ///     never send a negative size, but a bug or schema drift
    ///     could; without the clamp the format strings would render
    ///     nonsense like "-1 B" or "-2.5 KB".
    ///   - Files ≥ 1 GiB render in GB rather than overflowing into
    ///     "1500.0 MB" — chat attachments can legitimately exceed
    ///     1 MB (especially video), and rendering megabyte counts
    ///     past four digits is unreadable.
    ///   - TB is intentionally NOT added: `Int` arithmetic on
    ///     `1024*1024*1024*1024` overflows on 32-bit platforms and
    ///     chat-attachment size limits are well below 1 TB anyway.
    var formattedSize: String {
        let safeSize = max(0, file_size)
        let bytes = Double(safeSize)
        if bytes < 1024 {
            return "\(safeSize) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", bytes / 1024)
        } else if bytes < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB", bytes / (1024 * 1024))
        } else {
            return String(format: "%.1f GB", bytes / (1024 * 1024 * 1024))
        }
    }

    /// SF Symbol name matching the file type for list/icon rendering.
    ///
    /// Branch order matters: more specific MIME types must be checked
    /// before more general ones. For example, `text/html` contains both
    /// "text" and "html" — the `html` branch must come first so the icon
    /// is `globe` (not `doc.text`).
    var systemImageName: String {
        let mime = mime_type.lowercased()
        if mime.isEmpty { return "doc" }
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("video/") { return "film" }
        if mime.hasPrefix("audio/") { return "music.note" }
        if mime.contains("pdf") { return "doc.text.fill" }
        if mime.contains("zip") || mime.contains("compressed") { return "archivebox" }
        if mime.contains("json") { return "curlybraces" }
        // html must be checked before the generic "text" branch because
        // "text/html" contains both substrings.
        if mime.contains("html") { return "globe" }
        if mime.contains("text") { return "doc.text" }
        return "doc"
    }

    /// File extension lowercased without leading dot, e.g. "jpg", "pdf".
    var fileExtension: String {
        (filename as NSString).pathExtension.lowercased()
    }
}
