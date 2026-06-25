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
//  Marked `Sendable` so the type can be decoded/encoded from any
//  isolation domain — required under Swift 6 strict concurrency
//  (`-default-isolation=MainActor` + `NonisolatedNonsendingByDefault`)
//  because `JSONDecoder.decode(UserInfo.self, ...)` is called from
//  both MainActor and nonisolated contexts.
//

import Foundation

struct UserInfo: Codable, Identifiable, Equatable, Sendable {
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
