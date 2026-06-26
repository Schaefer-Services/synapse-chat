//
//  ChatMessage.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Single chat message as returned by the Synapse backend
//  (GET /chat/history, POST /chat/send, GET /chat/poll).
//
//  The `quoted_content`, `quoted_role`, and `files` fields are
//  populated by JOINs on the server side and may be `nil`.
//
//  Marked `nonisolated struct` to opt out of MainActor default
//  isolation — see `UserInfo.swift` for the rationale.
//

import Foundation

nonisolated struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let role: String              // "human" | "agent"
    let content: String
    let created_at: Int           // epoch seconds
    let read_at: Int?
    let reply_to_id: Int?

    // Populated via JOIN on the backend; may be absent in some responses.
    var quoted_content: String?
    var quoted_role: String?
    var files: [ChatFile]?

    // MARK: - Convenience

    var isHuman: Bool { role == "human" }
    var isAgent: Bool { role == "agent" }

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(created_at))
    }

    /// True when this message carries a quoted block from another message.
    ///
    /// Semantics: a "quote" is the visual reply banner. We require both
    /// `reply_to_id` (the structural link to the parent message) AND
    /// non-empty `quoted_content` (the snapshot of the parent's text that
    /// the backend pre-fills via JOIN). A reply whose parent was deleted
    /// will have `reply_to_id` set but `quoted_content` empty — we
    /// intentionally do NOT render an empty banner for that case.
    var hasQuotedContent: Bool {
        guard let q = quoted_content, !q.isEmpty else { return false }
        return reply_to_id != nil
    }
}
