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
        self.delay = delay
    }

    /// Schedules a new query. Cancels any previously scheduled
    /// emission, so only the latest query is emitted after the
    /// quiet period.
    func schedule(_ query: String) {
        task?.cancel()
        task = Task { [weak self] in
            guard let self = self else { return }
            do {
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

    nonisolated deinit {
        task?.cancel()
    }
}
