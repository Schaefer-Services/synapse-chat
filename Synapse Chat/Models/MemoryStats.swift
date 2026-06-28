//
//  MemoryStats.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Aggregate memory statistics returned by GET /memory/stats.
//
//  NOTE: /memory/stats requires Mind Key auth (not JWT). It is
//  primarily used by the LLM agent, not the human iOS client.
//  The iOS app uses this model only if a Mind Key is configured.
//
//  Marked `nonisolated struct` to opt out of MainActor default
//  isolation — see `UserInfo.swift` for the rationale.
//

import Foundation

nonisolated struct MemoryStats: Codable, Equatable, Sendable {
    let total: Int
    let categories: [String: Int]
    let priorities: [String: Int]
    let verified: Int
    let unverified: Int

    enum CodingKeys: String, CodingKey {
        case total, categories, priorities, verified, unverified
    }

    init(total: Int,
         categories: [String: Int] = [:],
         priorities: [String: Int] = [:],
         verified: Int,
         unverified: Int) {
        self.total = total
        self.categories = categories
        self.priorities = priorities
        self.verified = verified
        self.unverified = unverified
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        total = try container.decode(Int.self, forKey: .total)
        categories = try container.decodeIfPresent([String: Int].self, forKey: .categories) ?? [:]
        priorities = try container.decodeIfPresent([String: Int].self, forKey: .priorities) ?? [:]
        verified = try container.decode(Int.self, forKey: .verified)
        unverified = try container.decode(Int.self, forKey: .unverified)
    }

    /// Percentage of memories that have been verified, 0...100.
    var verifiedPercentage: Double {
        guard total > 0 else { return 0 }
        return Double(verified) / Double(total) * 100
    }
}
