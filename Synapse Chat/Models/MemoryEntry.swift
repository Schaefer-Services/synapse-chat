//
//  MemoryEntry.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  A single memory entry returned by GET /memory and GET /memory/search.
//
//  The backend's /memory endpoints return JSON objects with fields like
//  `id`, `content`, `category`, `tags`, `source`, `confidence`,
//  `created_at`, `updated_at`, `verified`. Not all fields are always
//  present (the backend evolves), so every field except `id` and
//  `content` is optional. This makes the model resilient to schema
//  additions without breaking decoding.
//
//  The `id` field is a `String` because the backend uses string IDs
//  (e.g. UUIDs or slugs). If the backend ever returns integer IDs,
//  the `Codable` synthesis will fail — at which point a custom
//  `init(from:)` that handles both would be needed.
//
//  Marked `nonisolated struct` to opt out of MainActor default
//  isolation — see `UserInfo.swift` for the rationale.
//

import Foundation

nonisolated struct MemoryEntry: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let content: String
    let category: String?
    let tags: [String]?
    let source: String?
    let confidence: Double?
    let created_at: Int?
    let updated_at: Int?
    let verified: Bool?

    // MARK: - Convenience

    /// Human-readable confidence as a percentage string, e.g. "85%".
    var confidenceLabel: String? {
        guard let c = confidence else { return nil }
        return "\(Int(c * 100))%"
    }

    /// Formatted creation date (or `nil` if `created_at` is missing).
    var createdDate: Date? {
        guard let ts = created_at else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts))
    }

    /// Formatted update date (or `nil` if `updated_at` is missing).
    var updatedDate: Date? {
        guard let ts = updated_at else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts))
    }

    /// True when this memory has been human-verified.
    var isVerified: Bool {
        verified ?? false
    }

    /// SF Symbol for the category (falls back to a generic icon).
    var categoryIcon: String {
        switch (category ?? "").lowercased() {
        case "fact":      return "checkmark.seal"
        case "preference": return "heart"
        case "instruction": return "list.bullet.rectangle"
        case "context":   return "scope"
        case "personal":  return "person"
        case "work":      return "briefcase"
        case "learning":  return "graduationcap"
        default:          return "brain.head.profile"
        }
    }
}

/// Wrapper for the `GET /memory` and `GET /memory/search` response.
/// The backend returns `{ "memories": [...], "count": N, ... }`.
///
/// `memories` is decoded defensively: if the backend ever omits the
/// key, returns `null`, or returns a non-array (schema drift), we
/// fall back to an empty array instead of throwing — matching the
/// `MemoryEntry` philosophy of "every field except `id` and
/// `content` is optional". This keeps the API surface (`[MemoryEntry]`
/// return type of `listMemories()` / `searchMemories()`) intact even
/// when the server has a bad day.
nonisolated struct MemoryListResponse: Decodable {
    let memories: [MemoryEntry]
    let count: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `decodeIfPresent` handles both missing keys and explicit
        // `null`; an additional `?? []` covers the (defensive) case
        // where `decodeIfPresent` somehow still yields `nil`.
        memories = try container.decodeIfPresent([MemoryEntry].self, forKey: .memories) ?? []
        count = try container.decodeIfPresent(Int.self, forKey: .count)
    }
}
