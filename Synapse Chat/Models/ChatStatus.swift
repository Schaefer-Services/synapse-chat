//
//  ChatStatus.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Agent online status, returned by GET /chat/status.
//
//  The backend derives the status from agent heartbeats:
//    online  (green)  — heartbeat < 60s ago
//    idle    (yellow) — heartbeat < 180s ago
//    offline (red)    — heartbeat > 180s ago or never
//
//  Marked `nonisolated struct` to opt out of MainActor default
//  isolation — see `UserInfo.swift` for the rationale.
//

import Foundation

nonisolated struct ChatStatus: Codable, Equatable, Sendable {
    let status: String            // "online" | "idle" | "offline"
    let color: String             // hex color, e.g. "#4ade80"
    let last_seen: Int            // epoch seconds, 0 if never
    let seconds_ago: Int          // seconds since last heartbeat, -1 if never
    let text: String              // human-readable, e.g. "5s ago" or "never"
    let last_online: String?      // optional formatted timestamp (not always present)

    // MARK: - Convenience

    var isOnline: Bool { status == "online" }
    var isIdle: Bool { status == "idle" }
    var isOffline: Bool { status == "offline" }

    var date: Date? {
        guard last_seen > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(last_seen))
    }
}
