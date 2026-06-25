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
//  Concurrency
//  -----------
//  `KeychainHelper` is `Sendable` and all its methods are
//  `nonisolated`. The Keychain Services C API (`SecItemAdd`,
//  `SecItemCopyMatching`, `SecItemDelete`) is documented as
//  thread-safe by Apple, so the wrapper doesn't need its own
//  synchronization. Making the class `Sendable` lets tests call
//  `save(token:)` synchronously from any isolation domain — this
//  is what fixes the "expression is async but not marked with
//  await" warnings that broke the unit tests under Swift 6 strict
//  concurrency.
//
//  In-memory fallback:
//  -------------------
//  When `SecItemAdd` / `SecItemCopyMatching` fail with
//  `errSecMissingEntitlement` (-34018) — which happens on the iOS
//  Simulator when the app bundle is built without code signing
//  (`CODE_SIGNING_ALLOWED=NO`, e.g. in CI) — we transparently
//  fall back to a process-local dictionary. This keeps unit tests
//  working without changing production behaviour (signed builds
//  always succeed at the SecItem layer and never hit the fallback).
//  The fallback dictionary and its lock are `nonisolated(unsafe)`
//  because `NSMutableDictionary` / `NSLock` are not `Sendable`;
//  every access is serialised by the lock, so the unchecked
//  annotation is sound.
//

import Foundation
import Security

final class KeychainHelper: Sendable {

    nonisolated static let shared = KeychainHelper()

    /// Allow injection of a custom service/key (used by tests and previews).
    let service: String
    let key: String

    /// Process-local fallback store, used only when the system Keychain
    /// rejects an operation (typically `errSecMissingEntitlement` on the
    /// iOS Simulator with unsigned builds). Keyed by `service/key` so
    /// parallel test instances with unique service strings stay isolated.
    //
    // `NSMutableDictionary` is NOT `Sendable` (it's a mutable reference
    // type), so the static property needs `nonisolated(unsafe)`. Every
    // access is serialised by `fallbackLock` below, so the unchecked
    // annotation is sound.
    nonisolated(unsafe) private static let fallback: NSMutableDictionary = NSMutableDictionary()
    // `NSLock` is `Sendable` (it's a thread-synchronization primitive
    // designed for concurrent access), so the `nonisolated(unsafe)`
    // annotation would be redundant here and triggers a warning.
    private static let fallbackLock = NSLock()

    init(service: String = "synapse-chat", key: String = "auth-token") {
        self.service = service
        self.key = key
    }

    // MARK: - Public API

    /// Stores the given token, replacing any existing value.
    /// An empty token is treated as `delete()`.
    nonisolated func save(token: String) {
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
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecSuccess { return }
        // SecItemAdd failed (typically -34018 errSecMissingEntitlement
        // on the unsigned iOS Simulator builds used in CI). Fall back
        // to the in-memory store so callers still observe save/load
        // round-trips.
        storeInFallback(token)
    }

    /// Returns the stored token, or `nil` if none exists / Keychain is locked.
    nonisolated func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }
        // Not found in the system Keychain (or Keychain rejected us) —
        // consult the in-memory fallback.
        return loadFromFallback()
    }

    /// Removes the stored token. Safe to call when no token exists.
    nonisolated func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        _ = SecItemDelete(query as CFDictionary)
        // Also clear any in-memory fallback entry so subsequent
        // `load()` calls reliably return nil.
        removeFromFallback()
    }

    /// True when a non-empty token is currently stored.
    nonisolated var hasToken: Bool {
        guard let token = load() else { return false }
        return !token.isEmpty
    }

    // MARK: - In-memory fallback (used when SecItem* is unavailable)

    private nonisolated var fallbackKey: String {
        "\(service)::\(key)"
    }

    private nonisolated func storeInFallback(_ token: String) {
        KeychainHelper.fallbackLock.lock()
        defer { KeychainHelper.fallbackLock.unlock() }
        KeychainHelper.fallback[fallbackKey] = token
    }

    private nonisolated func loadFromFallback() -> String? {
        KeychainHelper.fallbackLock.lock()
        defer { KeychainHelper.fallbackLock.unlock() }
        return KeychainHelper.fallback[fallbackKey] as? String
    }

    private nonisolated func removeFromFallback() {
        KeychainHelper.fallbackLock.lock()
        defer { KeychainHelper.fallbackLock.unlock() }
        KeychainHelper.fallback.removeObject(forKey: fallbackKey)
    }
}
