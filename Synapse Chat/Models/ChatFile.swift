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

    /// Human-readable file size, e.g. "1.2 KB", "3.4 MB".
    var formattedSize: String {
        let bytes = Double(file_size)
        if bytes < 1024 {
            return "\(file_size) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", bytes / 1024)
        } else {
            return String(format: "%.1f MB", bytes / (1024 * 1024))
        }
    }

    /// SF Symbol name matching the file type for list/icon rendering.
    var systemImageName: String {
        let mime = mime_type.lowercased()
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("video/") { return "film" }
        if mime.hasPrefix("audio/") { return "music.note" }
        if mime.contains("pdf") { return "doc.text.fill" }
        if mime.contains("zip") || mime.contains("compressed") { return "archivebox" }
        if mime.contains("json") { return "curlybraces" }
        if mime.contains("text") { return "doc.text" }
        if mime.contains("html") { return "globe" }
        return "doc"
    }

    /// File extension lowercased without leading dot, e.g. "jpg", "pdf".
    var fileExtension: String {
        (filename as NSString).pathExtension.lowercased()
    }
}
