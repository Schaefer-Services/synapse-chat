//
//  UserInfo.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Minimal user profile returned by POST /login and POST /register.
//  `display_name` is optional because the backend may omit it
//  (e.g. when the user registered without one).
//
//  Marked `nonisolated struct` to opt out of the project-wide
//  `-default-isolation=MainActor`. `Sendable` alone is NOT enough
//  under Xcode 26 — the `Decodable` / `Encodable` conformances
//  remain MainActor-isolated by default, which prevents the type
//  from being decoded from a nonisolated context (e.g. the
//  `SynapseAPI.perform<T: Decodable & Sendable>` helper). Marking
//  the whole struct `nonisolated` makes all its conformances
//  nonisolated too.
//

import Foundation

nonisolated struct UserInfo: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let email: String
    let display_name: String?

    // MARK: - Convenience

    /// Returns `display_name` if set, otherwise the local part of the email.
    var displayName: String {
        if let name = display_name, !name.isEmpty { return name }
        return email.split(separator: "@").first.map(String.init) ?? email
    }
}
