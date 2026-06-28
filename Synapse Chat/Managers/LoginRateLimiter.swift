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
//  Clock-source hardening
//  ----------------------
//  The cooldown is computed against `ProcessInfo.processInfo.systemUptime`
//  (a monotonic, boot-relative clock) — NOT against `Date()`. The wall
//  clock can be rolled forward by the user (or by an NTP sync), which
//  would let an attacker skip the cooldown by setting the device clock
//  ahead five minutes. The monotonic clock is immune to that attack.
//
//  Email-normalisation hardening
//  -----------------------------
//  The storage key is derived from a normalised form of the email:
//  lowercased, trimmed, AND with any `+suffix` stripped from the
//  local part. Without stripping `+suffix`, an attacker (or a user
//  with sticky fingers) can rotate through `alice+1@…`, `alice+2@…`,
//  `alice+3@…` and get a fresh rate-limit budget for each tag —
//  defeating the per-email protection. All of those addresses
//  deliver to the same inbox, so they should share a budget.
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
    ///
    /// Computed against the monotonic system uptime clock — see the
    /// class-level "Clock-source hardening" doc comment.
    func cooldownRemaining(for email: String) -> TimeInterval {
        guard let record = loadRecord(for: email) else { return 0 }
        let cooldown = cooldownDuration(for: record.failedAttempts)
        guard cooldown > 0 else { return 0 }
        // `systemUptime` is monotonic — it cannot go backwards and
        // is immune to user clock changes. We capture it once and
        // use it for both the persistence (in `recordFailure`) and
        // the elapsed calculation here, so the two stay consistent.
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - record.lastFailedUptime
        // Defensive: if `elapsed` is somehow negative (shouldn't be
        // possible with a monotonic clock, but a corrupted record
        // could do it), treat the cooldown as fully elapsed rather
        // than infinitely long.
        if elapsed < 0 { return 0 }
        let remaining = cooldown - elapsed
        return max(0, remaining)
    }

    /// Records a failed login attempt for `email`, incrementing the
    /// counter and updating the timestamp.
    func recordFailure(email: String) {
        var record = loadRecord(for: email) ?? AttemptRecord(
            failedAttempts: 0,
            lastFailedUptime: ProcessInfo.processInfo.systemUptime
        )
        record.failedAttempts += 1
        record.lastFailedUptime = ProcessInfo.processInfo.systemUptime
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
    ///
    /// `lastFailedUptime` is captured from `ProcessInfo.processInfo.systemUptime`
    /// — a monotonic, boot-relative clock that is immune to user clock
    /// changes. This is what prevents the cooldown from being bypassed
    /// by rolling the device clock forward.
    private struct AttemptRecord: Codable {
        var failedAttempts: Int
        var lastFailedUptime: TimeInterval
    }

    /// Normalises the email for storage-key derivation. Lowercases,
    /// trims whitespace, AND strips `+suffix` from the local part.
    ///
    /// Stripping `+suffix` is critical: `alice+spam@example.com` and
    /// `alice@example.com` deliver to the same inbox, so they must
    /// share a rate-limit budget. Without this normalisation, an
    /// attacker could rotate through `alice+1`, `alice+2`, … and get
    /// a fresh budget for each tag — defeating the per-email
    /// protection entirely.
    ///
    /// We also normalise Unicode to NFC so visually-identical
    /// addresses (e.g. `café@example.com` in NFD vs NFC form) hash
    /// to the same key.
    private nonisolated func storageKey(for email: String) -> String {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        // Normalise to NFC so combining-character sequences hash
        // consistently.
        let nfc = lower.precomposedStringWithCanonicalMapping

        // Strip `+suffix` from the local part. If there's no `@`,
        // (malformed email) we leave the string untouched — the
        // server will reject it anyway, and we don't want to
        // accidentally merge two malformed addresses into one
        // budget.
        var normalized = nfc
        if let atIndex = nfc.firstIndex(of: "@") {
            let localPart = nfc[..<atIndex]
            let domain = nfc[atIndex...]
            if let plusIndex = localPart.firstIndex(of: "+") {
                let stripped = localPart[..<plusIndex]
                normalized = String(stripped) + String(domain)
            }
        }

        // FNV-1a hash. Not cryptographically strong, but sufficient
        // for a UserDefaults key — we're not protecting secrets, just
        // avoiding storing the email in plain text on a jailbroken
        // device. SHA-256 would be overkill here (and would require
        // importing CryptoKit for no security benefit).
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

    /// Formats a duration as a localised "Xs", "Xm Ys", or "Xh Ym"
    /// string. The unit suffixes are looked up via NSLocalizedString
    /// so the cooldown message reads naturally in every supported
    /// language — previously the suffix was always English ("s",
    /// "m", "h") even when the surrounding template was translated,
    /// producing strings like "Bitte warten Sie 30s ab" in German.
    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        if total < 60 {
            return String(format: NSLocalizedString("login.rate_limited.duration_seconds", comment: ""), total)
        }
        if total < 3600 {
            let minutes = total / 60
            let secs = total % 60
            if secs > 0 {
                return String(format: NSLocalizedString("login.rate_limited.duration_minutes_seconds", comment: ""), minutes, secs)
            }
            return String(format: NSLocalizedString("login.rate_limited.duration_minutes", comment: ""), minutes)
        }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if minutes > 0 {
            return String(format: NSLocalizedString("login.rate_limited.duration_hours_minutes", comment: ""), hours, minutes)
        }
        return String(format: NSLocalizedString("login.rate_limited.duration_hours", comment: ""), hours)
    }
}
