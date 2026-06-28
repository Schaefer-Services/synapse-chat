//
//  Mind.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  A Mind represents an AI "brain" on the Synapse server. Each user can
//  have multiple Minds. A Mind has a name, optional description, and a
//  Mind Key (used for /memory/* and /chat/reply endpoints).
//
//  Returned by:
//    - POST /minds (create) → includes `mind_key` in the response
//    - GET  /minds (list) → `mind_key` may be truncated or omitted
//    - DELETE /minds/:id (delete)
//
//  The `mind_key` is only fully returned on creation. On list, it may
//  be present (truncated) or null — the server protects the full key.
//  Users should copy the key immediately after creation.
//
//  Marked `nonisolated struct` to opt out of MainActor default isolation.
//

import Foundation

nonisolated struct Mind: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let description: String?
    let mind_key: String?
    let created_at: Int?
    let last_access: Int?

    // MARK: - Convenience

    /// Formatted creation date (or `nil` if `created_at` is missing).
    var createdDate: Date? {
        guard let ts = created_at else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts))
    }

    /// Formatted last-access date (or `nil` if `last_access` is missing
    /// or 0).
    var lastAccessDate: Date? {
        guard let ts = last_access, ts > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts))
    }

    /// True when a Mind Key is available (non-nil and non-empty).
    var hasMindKey: Bool {
        guard let key = mind_key else { return false }
        return !key.isEmpty
    }
}

/// Response from POST /minds — wraps the created Mind with a status
/// and a human-readable message.
nonisolated struct CreateMindResponse: Decodable {
    let status: String
    let mind: Mind
    let message: String?
}

/// Response from GET /minds — a paginated list.
///
/// `minds` and `count` are decoded defensively: if the backend ever
/// omits either key or returns `null`, we fall back to `[]` / `0`
/// respectively. This mirrors the resilience already applied to
/// `MemoryListResponse` and prevents a single missing field from
/// breaking the entire `listMinds()` flow (which would otherwise
/// surface as a generic `.decoding` error to the user).
nonisolated struct ListMindsResponse: Decodable {
    let minds: [Mind]
    let count: Int

    enum CodingKeys: String, CodingKey {
        case minds
        case count
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minds = try container.decodeIfPresent([Mind].self, forKey: .minds) ?? []
        count = try container.decodeIfPresent(Int.self, forKey: .count) ?? 0
    }
}
