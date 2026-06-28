//
//  ActiveMindStore.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 27.06.26.
//
//  Tracks which Mind ID is currently bound to the active Mind Key.
//
//  WHY THIS EXISTS
//  ---------------
//  `SynapseAPI.mindKey` returns the *currently active* Mind Key, but
//  nothing in the system records *which Mind that key belongs to*.
//  This matters for the "delete active Mind" flow:
//
//    - When the user creates a Mind in-app and taps "Use this Mind &
//      Close", we store the new mind's full key in the Keychain via
//      `api.setMindKey(key)`. The Mind's `id` is known at that
//      moment but is not persisted anywhere.
//    - When the user later lists their Minds (via `GET /minds`), the
//      server deliberately omits or truncates `mind_key` for security.
//      So `Mind.mind_key` on a listed Mind is typically `nil`.
//    - The previous `deleteMind(_:)` implementation compared
//      `api.mindKey == mind.mind_key` to decide whether to clear the
//      active key. Because `mind.mind_key` from the list is `nil`
//      while `api.mindKey` is the full key, that comparison was
//      almost always `false` — meaning deleting the active Mind
//      silently left its key in the Keychain, and the user would see
//      "Mind Key configured" in Settings even though the Mind no
//      longer existed on the server.
//
//  THE FIX
//  -------
//  `ActiveMindStore` persists the active Mind's `id` alongside the
//  Mind Key. Deleting a Mind whose `id` matches the stored value
//  clears both the Mind Key (via `api.setMindKey("")`) and the
//  stored active Mind ID.
//
//  CONCURRENCY
//  -----------
//  `UserDefaults` is documented as thread-safe by Apple. To satisfy
//  Swift 6 strict concurrency under `NonisolatedNonsendingByDefault`
//  we still serialise access with an `NSLock`, because the static
//  `UserDefaults.standard` reference is not formally `Sendable` in
//  the SDKs that ship with iOS 15. All public API is `nonisolated`
//  so callers don't need to be on the MainActor.
//

import Foundation

enum ActiveMindStore {

    /// UserDefaults key for the active Mind's ID.
    nonisolated(unsafe) private static let defaultsKey = "synapse.mind.activeMindId"

    /// Lock that serialises reads and writes of the active Mind ID.
    /// `NSLock` is itself thread-safe and may be safely held from
    /// any isolation domain.
    private static let lock = NSLock()

    /// The currently active Mind's ID, or `nil` if no Mind has been
    /// explicitly activated via `setActive(_:forKey:)`.
    ///
    /// Reads return `nil` when the user pasted a Mind Key manually
    /// into Settings rather than activating a Mind from the in-app
    /// Mind Manager — in that case we can't know which Mind the key
    /// belongs to, and `deleteMind` won't auto-clear the key. This
    /// is the same behaviour as before, but is now an explicit
    /// documented state instead of a silent comparison failure.
    static var activeMindId: String? {
        lock.lock()
        defer { lock.unlock() }
        return UserDefaults.standard.string(forKey: defaultsKey)
    }

    /// Records the active Mind's ID. Pass `nil` to clear it (e.g.
    /// when the user clears the Mind Key in Settings).
    ///
    /// This does NOT modify the Mind Key itself — that lives in the
    /// Keychain via `SynapseAPI.setMindKey(_:)`. The two are paired
    /// by convention: callers that set the Mind Key should also set
    /// the active Mind ID, and callers that clear the Mind Key
    /// should also clear the active Mind ID.
    static func setActive(_ mindId: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let mindId = mindId, !mindId.isEmpty {
            UserDefaults.standard.set(mindId, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    /// Returns `true` when the given Mind ID matches the stored
    /// active Mind ID. Used by `MindManagementView.deleteMind` to
    /// decide whether clearing the active key is appropriate.
    static func isActive(_ mindId: String) -> Bool {
        guard let active = activeMindId else { return false }
        return active == mindId
    }
}
