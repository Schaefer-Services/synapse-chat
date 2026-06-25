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

    /// Percentage of memories that have been verified, 0...100.
    var verifiedPercentage: Double {
        guard total > 0 else { return 0 }
        return Double(verified) / Double(total) * 100
    }
}
