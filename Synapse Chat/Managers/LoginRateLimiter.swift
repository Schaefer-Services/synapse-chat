//
//  LoginRateLimiter.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  Client-side brute-force protection for the login flow.
//
//  Tracks failed login attempts per email address and enforces
//  exponential backoff. While the server enforces rate limiting (HTTP
//  429), the client should not fire unlimited requests — this protects
//  against credential stuffing from the device, reduces server load,
//  and gives the user immediate local feedback.
//
//  Cooldown schedule (Bug D.2):
//    1-2 failed attempts: no cooldown
//    3-4 failed attempts: 5s cooldown
//    5-7 failed attempts: 30s cooldown
//    8+ failed attempts:  5min cooldown (300s)
//
//  The limiter is per-email, so a typo in one email doesn't block
//  another. Attempt counts persist to UserDefaults (not the Keychain —
//  the data is not secret, just a counter). The limiter resets on
//  successful login.
//
//  Concurrency: `@MainActor`-isolated because it's used from
//  `LoginView.submit()` which is already on MainActor, and because
//  UserDefaults reads/writes from a nonisolated context can race.
//

import Foundation

@MainActor
final class LoginRateLimiter {

    /// UserDefaults key prefix for persisted attempt data.
    /// Stored as `synapse.loginrate.<email-hash>` → JSON blob.
    private nonisolated static let keyPrefix = "synapse.loginrate."

    // MARK: - Public API

    /// Returns `true` if a login attempt for `email` is allowed right now.
    /// Returns `false` if the user is in a cooldown period.
    func canAttempt(email: String) -> Bool {
        cooldownRemaining(for: email) <= 0
    }

    /// Returns the remaining cooldown in seconds for `email`.
    /// Returns 0 if no cooldown is active.
    func cooldownRemaining(for email: String) -> TimeInterval {
        guard let record = loadRecord(for: email) else { return 0 }
        let cooldown = cooldownDuration(for: record.failedAttempts)
        guard cooldown > 0 else { return 0 }
        let elapsed = Date().timeIntervalSince(record.lastFailedAt)
        let remaining = cooldown - elapsed
        return max(0, remaining)
    }

    /// Records a failed login attempt for `email`, incrementing the
    /// counter and updating the timestamp.
    func recordFailure(email: String) {
        var record = loadRecord(for: email) ?? AttemptRecord(failedAttempts: 0, lastFailedAt: Date())
        record.failedAttempts += 1
        record.lastFailedAt = Date()
        saveRecord(record, for: email)
    }

    /// Resets the attempt counter for `email` — called after a
    /// successful login.
    func recordSuccess(email: String) {
        clearRecord(for: email)
    }

    /// Returns a human-readable cooldown message for the UI, or `nil`
    /// if no cooldown is active.
    func cooldownMessage(for email: String) -> String? {
        let remaining = cooldownRemaining(for: email)
        guard remaining > 0 else { return nil }
        let record = loadRecord(for: email)
        let attempts = record?.failedAttempts ?? 0
        let duration = formatDuration(remaining)
        if attempts >= 8 {
            return String(format: NSLocalizedString("login.rate_limited.many_attempts", comment: ""), duration)
        }
        if attempts >= 5 {
            return String(format: NSLocalizedString("login.rate_limited.multiple_attempts", comment: ""), duration)
        }
        return String(format: NSLocalizedString("login.rate_limited.wait", comment: ""), duration)
    }

    // MARK: - Cooldown schedule

    /// Returns the cooldown duration in seconds for the given number of
    /// failed attempts. The schedule is exponential:
    ///   0-2 attempts → 0s (no cooldown)
    ///   3-4 attempts → 5s
    ///   5-7 attempts → 30s
    ///   8+  attempts → 300s (5 minutes)
    private func cooldownDuration(for failedAttempts: Int) -> TimeInterval {
        switch failedAttempts {
        case 0...2:  return 0
        case 3...4:  return 5
        case 5...7:  return 30
        default:     return 300
        }
    }

    // MARK: - Persistence

    /// Persistence record for a single email's attempt history.
    private struct AttemptRecord: Codable {
        var failedAttempts: Int
        var lastFailedAt: Date
    }

    /// Hashes the email to a stable UserDefaults key. We hash (not
    /// encrypt) because:
    /// 1. The key is just an identifier, not secret data.
    /// 2. Hashing avoids storing the email in plain text in
    ///    UserDefaults (which is readable on a jailbroken device).
    /// 3. SHA-256 via CryptoKit is deterministic and collision-free
    ///    for practical purposes.
    private nonisolated func storageKey(for email: String) -> String {
        // Simple hash (not cryptographically strong, but sufficient for
        // a UserDefaults key — we're not protecting secrets here).
        // Using a simple FNV-1a variant to avoid importing CryptoKit
        // for a non-security-critical key.
        let normalized = email.lowercased().trimmingCharacters(in: .whitespaces)
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return Self.keyPrefix + String(hash, radix: 16)
    }

    private func loadRecord(for email: String) -> AttemptRecord? {
        let key = storageKey(for: email)
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(AttemptRecord.self, from: data)
    }

    private func saveRecord(_ record: AttemptRecord, for email: String) {
        let key = storageKey(for: email)
        if let data = try? JSONEncoder().encode(record) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func clearRecord(for email: String) {
        let key = storageKey(for: email)
        UserDefaults.standard.removeObject(forKey: key)
    }

    // MARK: - Formatting

    /// Formats a duration as "Xs", "Xm Ys", or "Xh Ym".
    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        if total < 60 {
            return "\(total)s"
        }
        if total < 3600 {
            let minutes = total / 60
            let secs = total % 60
            return secs > 0 ? "\(minutes)m \(secs)s" : "\(minutes)m"
        }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
    }
}
