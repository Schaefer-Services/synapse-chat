//
//  KeychainHelper.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Thin wrapper around the iOS/macOS Keychain Services API for
//  securely storing the Synapse JWT auth token.
//
//  - Service:  "synapse-chat"
//  - Account:  "auth-token"
//  - Accessibility: WhenUnlockedThisDeviceOnly
//      (token is only readable while the device is unlocked;
//       not synced to iCloud Keychain; survives reboots until
//       next unlock)
//
//  All operations are best-effort: a missing token returns `nil`
//  from `load()` rather than throwing — callers can simply treat
//  "no token" as "not authenticated".
//

import Foundation
import Security

final class KeychainHelper {

    nonisolated static let shared = KeychainHelper()

    /// Allow injection of a custom service/key (used by tests and previews).
    let service: String
    let key: String

    init(service: String = "synapse-chat", key: String = "auth-token") {
        self.service = service
        self.key = key
    }

    // MARK: - Public API

    /// Stores the given token, replacing any existing value.
    /// An empty token is treated as `delete()`.
    func save(token: String) {
        guard !token.isEmpty else {
            delete()
            return
        }
        let data = Data(token.utf8)
        // Always delete first so we don't get errSecDuplicateItem.
        delete()
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        // We ignore the status — if saving fails, `load()` will simply
        // return nil and the user will be asked to log in again.
        _ = SecItemAdd(attributes as CFDictionary, nil)
    }

    /// Returns the stored token, or `nil` if none exists / Keychain is locked.
    func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Removes the stored token. Safe to call when no token exists.
    func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    /// True when a non-empty token is currently stored.
    var hasToken: Bool {
        guard let token = load() else { return false }
        return !token.isEmpty
    }
}
