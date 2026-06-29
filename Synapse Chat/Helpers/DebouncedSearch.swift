//
//  DebouncedSearch.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  Coalesces rapid search-input changes into a single action after a
//  quiet period. Used by `MemoryBrowserView` to avoid firing an API
//  request on every keystroke.
//
//  Usage:
//    1. Create `@StateObject private var search = DebouncedSearch(delay: 0.4)`
//    2. In `.onChange(of: searchText)`, call `search.schedule(searchText)`
//    3. Observe `search.debouncedQuery` for the settled value
//    4. Trigger the API call when `debouncedQuery` changes
//
//  Concurrency
//  -----------
//  `DebouncedSearch` is `@MainActor`-isolated because it owns published
//  UI state (`debouncedQuery`). The internal `Task` is cancelled and
//  recreated on each `schedule` call, so only the latest input wins.
//  `[weak self]` prevents the Task from keeping the object alive if
//  the owning view is deallocated.
//

import Foundation
import Combine

@MainActor
final class DebouncedSearch: ObservableObject {

    /// The settled query text after the quiet period. Bind to this
    /// to trigger the actual search API call.
    @Published var debouncedQuery: String = ""

    /// The delay in seconds before the query is considered settled.
    let delay: TimeInterval

    private var task: Task<Void, Never>?

    init(delay: TimeInterval = 0.4) {
        // Clamp non-finite or negative delays to 0 — `UInt64(non-finite)`
        // would otherwise trap at runtime inside `Task.sleep` (see the
        // `schedule(_:)` body). A non-finite or negative delay is
        // meaningless for a debounce, so we coerce it to "fire immediately".
        //
        // `Double.isFinite` rejects both NaN and ±Infinity. Without this
        // guard, `DebouncedSearch(delay: .nan).schedule(...)` crashes
        // with `Fatal error: Double value cannot be converted to UInt64
        // because it is either outside of the valid range or not finite`.
        // (The previous `max(0, delay)` clamp only handled the negative
        // case — `max(0, .nan)` evaluates to `.nan` per IEEE 754
        // comparison rules, so NaN slipped through unchanged.)
        self.delay = (delay.isFinite && delay >= 0) ? delay : 0
    }

    /// Schedules a new query. Cancels any previously scheduled
    /// emission, so only the latest query is emitted after the
    /// quiet period.
    func schedule(_ query: String) {
        task?.cancel()
        task = Task { [weak self] in
            guard let self = self else { return }
            do {
                // `self.delay` is guaranteed ≥ 0 by `init`, so the
                // `UInt64` conversion can never trap on a negative
                // Double (which would otherwise crash the process).
                try await Task.sleep(nanoseconds: UInt64(self.delay * 1_000_000_000))
            } catch {
                // Cancelled — a newer schedule() call superseded us.
                return
            }
            guard !Task.isCancelled else { return }
            self.debouncedQuery = query
        }
    }

    /// Cancels any pending emission and resets the debounced query.
    func reset() {
        task?.cancel()
        task = nil
        debouncedQuery = ""
    }

    /// `deinit` is intentionally NOT `nonisolated`: under
    /// `SWIFT_APPROACHABLE_CONCURRENCY = YES` + `SWIFT_DEFAULT_ACTOR_ISOLATION
    /// = MainActor`, SE-0371 (Isolated synchronous deinit) makes the
    /// deinit run on the MainActor when the last reference is released
    /// from any thread. This is REQUIRED here because `task` is a
    /// MainActor-isolated stored property — accessing it from a
    /// `nonisolated` deinit would be a data race (the MainActor could
    /// be concurrently writing to `task` in `schedule(_:)` or
    /// `reset()`). Marking this deinit `nonisolated` (as it previously
    /// was) opts OUT of that safety and reintroduces the race.
    deinit {
        // `Task.cancel()` is itself thread-safe, but reading the
        // `task` property is not — so we still need the MainActor
        // isolation provided by the (default) isolated deinit.
        task?.cancel()
    }
}
