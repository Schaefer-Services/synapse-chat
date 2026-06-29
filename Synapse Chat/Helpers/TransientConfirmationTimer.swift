//
//  TransientConfirmationTimer.swift
//  Synapse Chat
//
//  Created by User Journey Review on 30.06.26.
//
//  Manages a transient confirmation indicator that auto-clears after
//  a fixed duration. Cancels any prior reset Task before starting a
//  new one, so repeated triggers EXTEND the indicator's visibility
//  window rather than clearing it prematurely.
//
//  WHY THIS EXISTS
//  ---------------
//  Bug J4.1: `MindManagementView.copyKey`, `setKey`, and
//  `CreateMindView`'s copy button all show a transient "✓"
//  confirmation that auto-clears after ~2 seconds via a deferred
//  `Task.sleep`. Previously, tapping the button twice within the
//  2-second window caused the FIRST tap's Task to wake and clear
//  the indicator — even though the second tap should have reset the
//  timer. The indicator vanished prematurely, giving the user no
//  feedback that the second tap registered.
//
//  The fix is to cancel the prior Task before starting a new one.
//  This class encapsulates that pattern so it can be unit-tested
//  in isolation (the SwiftUI view methods are not directly callable
//  from tests).
//
//  CONCURRENCY
//  -----------
//  `@MainActor`-isolated because the `activeId` published property
//  is observed by SwiftUI views. The internal `Task` is cancelled
//  and recreated on each `activate(_:)` call, so only the latest
//  activation wins. `[weak self]` prevents the Task from keeping
//  the object alive if the owning view is deallocated.
//

import Foundation
import Combine

@MainActor
final class TransientConfirmationTimer: ObservableObject {

    /// The currently-active confirmation ID, or `nil` when no
    /// confirmation is showing. Bind to this from the UI to show/hide
    /// the "✓" indicator.
    @Published private(set) var activeId: String?

    /// How long after the most recent `activate(_:)` call the
    /// indicator should remain visible before auto-clearing.
    let duration: TimeInterval

    private var resetTask: Task<Void, Never>?

    init(duration: TimeInterval = 2.0) {
        // Clamp non-finite or negative durations to 0 — same
        // defensive pattern as `DebouncedSearch.init`.
        self.duration = (duration.isFinite && duration >= 0) ? duration : 0
    }

    /// Activates the confirmation indicator for `id`, cancelling any
    /// prior activation. The indicator auto-clears after `duration`
    /// seconds. Calling `activate` again with the same or different
    /// `id` before the timer expires resets the window — the
    /// indicator stays visible for `duration` seconds after the
    /// MOST RECENT call.
    func activate(_ id: String) {
        // Bug J4.1: Cancel the prior reset Task BEFORE starting a
        // new one. Without this, the first tap's Task would wake
        // after `duration` and clear the indicator, even though the
        // second tap should have extended the window.
        resetTask?.cancel()
        activeId = id
        resetTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                try await Task.sleep(nanoseconds: UInt64(self.duration * 1_000_000_000))
            } catch {
                // Cancelled — a newer activate() call superseded us.
                return
            }
            guard !Task.isCancelled else { return }
            // Only clear if the active id is STILL the one we set.
            // A newer activate() with a different id would have
            // changed activeId AND cancelled this Task; the
            // cancellation check above guards the timing edge.
            if self.activeId == id {
                self.activeId = nil
            }
        }
    }

    /// Immediately deactivates the indicator and cancels any pending
    /// auto-clear. Safe to call when no indicator is active.
    func deactivate() {
        resetTask?.cancel()
        resetTask = nil
        activeId = nil
    }

    deinit {
        resetTask?.cancel()
    }
}
