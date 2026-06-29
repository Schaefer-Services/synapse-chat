//
//  ChatViewModel.swift
//  Synapse Chat
//
//  ObservableObject that drives the chat screen:
//  - Loads message history via `SynapseAPI.getChatHistory(limit:)`
//  - Sends text + file messages via `sendMessage` / `sendMessageWithFiles`
//  - Polls for new agent messages every 3 seconds (Timer-based)
//  - Tracks agent online status (GET /chat/status) and unread count
//
//  All network calls go through the shared `SynapseAPI` instance.
//  Errors are surfaced via the `error` published property so the
//  UI can bind directly without do/catch at call sites.
//

import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

// Note: `.synapseSessionExpired` is declared in `AuthManager.swift`
// alongside `.synapseUserLoggedOut` so all auth-related notification
// names live in one place. `ChatViewModel` posts it when a 401 is
// observed mid-session; `AuthManager` observes it and triggers
// `logout()`.

@MainActor
final class ChatViewModel: ObservableObject {

    // MARK: - Published state

    @Published var messages: [ChatMessage] = []
    @Published var chatStatus: ChatStatus?
    @Published var unreadCount: Int = 0
    @Published var isLoading = false
    @Published var error: String?
    @Published var isSending = false
    @Published var replyTo: ChatMessage?
    @Published var downloadingFile: ChatFile?
    @Published var previewItem: PreviewItem?

    // Bug J10.1: Network-connectivity indicator. Set to `true` when a
    // poll fails with a transport-level (`SynapseAPIError.network`)
    // error; cleared on the next successful poll. Drives a non-blocking
    // banner at the top of the chat so the user understands why new
    // messages aren't arriving, instead of assuming the app is broken.
    @Published var isOffline: Bool = false

    // Bug J6.1: Distinguishes "uploading a file attachment" from
    // "waiting for the agent's text reply". Both previously flipped
    // `isSending = true`, which drove the "Synapse is thinking…"
    // indicator — misleading during a multi-megabyte upload. The chat
    // view now reads `isUploading` to switch the indicator to
    // "Uploading…" while the multipart request is in flight.
    @Published var isUploading: Bool = false

    // MARK: - Private

    private let api: SynapseAPI
    private let downloadManager: FileDownloadManager
    /// Holds the polling task handle. Mutation is MainActor-only (via
    /// `startPolling` / `stopPolling`). Reads from `nonisolated deinit`
    /// are safe because by the time `deinit` runs, no other reference to
    /// `self` exists, so no concurrent mutation can occur. `Task<Void, Never>`
    /// is `Sendable`, so passing the handle to `.cancel()` from any actor
    /// is safe.
    nonisolated(unsafe) private var pollTask: Task<Void, Never>?
    /// True while a poll tick is in flight. Prevents overlapping polls
    /// when the network is slow (a single poll can take longer than the
    /// 3 s interval). Replaces the previous `!isLoading` guard which
    /// also suppressed legitimate polls during initial history load.
    ///
    /// `internal` (not `private`) so `@testable import` tests can simulate
    /// an in-flight poll when verifying the `needsRePoll` re-poll mechanism.
    var isPolling = false
    /// Set to `true` when `pollForNewMessages` is called while another poll
    /// is already in flight. The in-flight poll checks this flag after each
    /// iteration and runs one more pass if it was set — so a post-send poll
    /// (from `sendMessage`) is never silently dropped just because a regular
    /// poll tick happened to be running. See `pollForNewMessages` below.
    ///
    /// `internal` for test access.
    var needsRePoll = false
    private var lastSeenMessageId: Int = 0
    /// Set of known message IDs for O(1) duplicate detection in
    /// `appendIfNew`. Kept in sync with the `messages` array.
    private var knownMessageIds: Set<Int> = []

    /// Interval in seconds between poll calls. Adaptive to reduce battery
    /// drain during inactivity (Bug E.5):
    /// - Active (user sent a message in the last 60s): 3s
    /// - Idle (no user activity for 60s): 10s
    /// - Background (app moved to background): 30s
    /// `internal` (not `private`) so `@testable import` tests can
    /// verify adaptive intervals.
    var pollInterval: TimeInterval {
        let elapsed = Date().timeIntervalSince(lastUserActivity)
        if elapsed < 60 {
            return 3.0   // Active
        } else {
            return 10.0  // Idle
        }
    }

    /// Background poll interval (when the app is not in the foreground).
    /// `internal` for test access.
    let backgroundPollInterval: TimeInterval = 30.0

    /// Timestamp of the last user activity (sending a message, loading
    /// history). Used to determine the adaptive poll interval.
    /// `internal` for test access.
    var lastUserActivity: Date = .distantPast

    /// Whether the app is currently in the foreground.
    /// `internal` for test access.
    var isForegrounded: Bool = true

    // MARK: - Init

    /// `api` is injectable so unit tests can attach a mock `URLSession`
    /// via `SynapseAPI(session:)`. Production callers should use the
    /// default (`SynapseAPI()`).
    init(api: SynapseAPI = SynapseAPI(), downloadManager: FileDownloadManager? = nil) {
        self.api = api
        self.downloadManager = downloadManager ?? FileDownloadManager(api: api)
    }

    /// Stops the poll loop before deallocation. Marked `nonisolated` so
    /// Swift 6 strict concurrency accepts the read of `pollTask` (which
    /// is annotated `nonisolated(unsafe)` above; see comment there for
    /// the safety argument).
    nonisolated deinit {
        pollTask?.cancel()
    }

    // MARK: - History

    /// Fetches the most recent chat history from the server and merges
    /// it with any locally-known messages that the server hasn't yet
    /// acknowledged.
    ///
    /// **Race-condition fix:** Previously this method did
    /// `self.messages = history.sorted(...)`, which silently wiped any
    /// message that `sendMessage` had appended to `messages` *during*
    /// the `await api.getChatHistory(...)` call — e.g. the user typed and
    /// sent a message while the initial history load was still running.
    /// The sent message would disappear from the UI until the next poll
    /// tick fetched it back from the server.
    ///
    /// **Merge strategy:** We preserve locally-known messages whose id
    /// is strictly greater than the highest id in the server response.
    /// The server returns the most recent N messages (N ≤ 200), so any
    /// locally-known message with a higher id than the server's max must
    /// be a just-sent message that hasn't been persisted yet (replication
    /// lag, or the send is still in flight). Messages with ids ≤ the
    /// server's max are either in the server response (and thus replaced
    /// by the fresh copy) or have been rotated out / deleted (and should
    /// be discarded — keeping them would prevent `pruneStaleReplyTo`
    /// from clearing stale reply targets).
    func loadHistory() async {
        isLoading = true
        error = nil
        lastUserActivity = Date()
        do {
            let history = try await api.getChatHistory(limit: 200)
            // Preserve locally-known messages whose id is higher than
            // the server's max id (just-sent messages not yet persisted).
            let maxServerId = history.map(\.id).max() ?? 0
            let locallyPending = self.messages.filter { $0.id > maxServerId }
            let merged = (history + locallyPending).sorted(by: { $0.id < $1.id })
            self.messages = merged
            self.knownMessageIds = Set(merged.map(\.id))
            if let last = merged.last {
                // Use max() so we never regress lastSeenMessageId if a
                // locally-known message has a higher id than the server's
                // latest (e.g. just-sent message still propagating).
                self.lastSeenMessageId = max(self.lastSeenMessageId, last.id)
            }
            // Clear `replyTo` if the referenced message is no longer in
            // the list (e.g. the server rotated it out of the history
            // window, or it was deleted server-side).
            pruneStaleReplyTo()
            // A successful load means we're back online (if we weren't).
            if isOffline { isOffline = false }
            await refreshUnread()
            await refreshStatus()
        } catch {
            // Cycle K.2: When `.task` (or a manual `Task { await
            // vm.loadHistory() }`) is cancelled — e.g. the user
            // navigates away from ChatView during the initial history
            // load — URLSession aborts the in-flight `data(for:)` call
            // with `URLError(.cancelled)`. `SynapseAPI.performRaw`
            // wraps that in `.network(...)`, which the branches below
            // would otherwise classify as a transport failure (flipping
            // `isOffline = true`) and surface as a user-facing error
            // alert. Cancellation is NOT a network failure — bail out
            // before mutating any published state so the next
            // appearance of ChatView starts from a clean slate.
            if Task.isCancelled {
                isLoading = false
                return
            }
            // Bug J11.7: Route auth errors through the session-expiry
            // flow instead of surfacing a generic error alert. A 401
            // here means the JWT expired between the last successful
            // poll and this explicit refresh — the user should be
            // logged out, not left staring at an error alert they
            // can't dismiss into a working chat.
            if isAuthError(error) {
                NotificationCenter.default.post(name: .synapseSessionExpired, object: nil)
                isLoading = false
                return
            }
            // Bug J10.7: Surface offline state via the banner instead
            // of (or in addition to) the error alert, so the user
            // understands the failure is transient.
            if isNetworkError(error) {
                isOffline = true
            }
            self.error = errorMessage(error)
        }
        isLoading = false
    }

    // MARK: - Send

    /// Sends a plain text message. The shared `SynapseAPI.sendMessage`
    /// returns the persisted message which we append to `messages`.
    ///
    /// **Bug J6.2 / J10.2:** Returns a `Bool` indicating success so the
    /// caller (`ChatView.sendCurrentDraft`) can decide whether to clear
    /// the input field / pending-files list or restore them for the user
    /// to retry. Previously the draft was cleared unconditionally BEFORE
    /// the network call, so a failed send (offline, 5xx, expired JWT)
    /// wiped the user's text with no way to recover it short of
    /// re-typing.
    ///
    /// **Bug J11.2:** On a 401 (`.unauthorized` / `.notAuthenticated` /
    /// `.invalidCredentials`) the view model posts
    /// `.synapseSessionExpired` so `AuthManager` can log the user out
    /// and route them back to `LoginView`. Without this, the user could
    /// keep tapping Send and seeing the same "Session expired" error
    /// alert with no escape hatch.
    @discardableResult
    func sendMessage(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard !isSending else { return false }

        isSending = true
        error = nil
        lastUserActivity = Date()

        let replyId = replyTo?.id
        // Capture the reply target so we can restore it if the send
        // fails. Previously the reply bar was cleared unconditionally
        // and a network failure left the user with no reply context —
        // they had to long-press the message again to retry.
        let capturedReplyTo = replyTo
        replyTo = nil

        do {
            let sent = try await api.sendMessage(
                content: trimmed,
                replyToId: replyId
            )
            appendIfNew(sent)
            lastSeenMessageId = max(lastSeenMessageId, sent.id)
            // A successful send means we're back online (if we weren't).
            isOffline = false
            // Pull any new agent replies that came in while sending.
            await pollForNewMessages()
            isSending = false
            return true
        } catch {
            // Restore the reply context so the user can retry without
            // having to re-select the message they were replying to.
            replyTo = capturedReplyTo
            handleSendError(error)
            isSending = false
            return false
        }
    }

    /// Sends a message with file attachments. Each URL is loaded into
    /// Data and forwarded to `SynapseAPI.sendMessageWithFiles` as a
    /// (data, filename, mimeType) tuple.
    ///
    /// **Pre-upload validation (Bug A.3):** Before reading any file into
    /// memory, each URL's on-disk size is checked via `URLResourceValues
    /// .fileSize` — a metadata read that does NOT load the file contents.
    /// Files larger than `SynapseAPI.maxAttachmentBytes` are rejected
    /// with a clear local error, avoiding a wasted multi-megabyte upload
    /// that the server would reject with HTTP 413 anyway.
    ///
    /// **Security-scoped access (Bug A.4):** URLs returned by
    /// `fileImporter` are security-scoped when the file lives outside
    /// the app's sandbox (iCloud Drive, Files app providers, third-party
    /// document extensions). `Data(contentsOf:)` on such a URL fails
    /// with a permission error unless `startAccessingSecurityScoped-
    /// Resource()` is called first. Each read is wrapped in a
    /// start/stop pair, with the stop in `defer` so the scope is
    /// released even if the read throws.
    ///
    /// **Bug J6.1 / J6.3:** Returns a `Bool` indicating success and
    /// flips `isUploading = true` while the multipart request is in
    /// flight so the chat view can show "Uploading…" instead of the
    /// misleading "Synapse is thinking…" indicator. The reply context
    /// is captured and restored on failure so the user can retry
    /// without re-selecting the message they were replying to.
    @discardableResult
    func sendFiles(_ text: String, _ files: [URL]) async -> Bool {
        guard !files.isEmpty else {
            return await sendMessage(text)
        }
        guard !isSending else { return false }

        isSending = true
        isUploading = true
        error = nil
        lastUserActivity = Date()

        let replyId = replyTo?.id
        let capturedReplyTo = replyTo
        replyTo = nil

        // Read each URL into memory and pair it with its filename + MIME.
        // We use `[(data: Data, filename: String, mimeType: String)]` to
        // match SynapseAPI.sendMessageWithFiles' signature exactly.
        var payloads: [(data: Data, filename: String, mimeType: String)] = []
        for url in files {
            // --- Bug A.3: client-side size pre-validation ---
            // Read the file size from URL metadata (no file contents
            // loaded into memory). This catches oversized files before
            // we spend bandwidth and RAM on them.
            let fileSize: Int
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                fileSize = values.fileSize ?? 0
            } catch {
                self.error = String(format: NSLocalizedString("chat.error.read_file_format", comment: ""), url.lastPathComponent, error.localizedDescription)
                replyTo = capturedReplyTo
                isUploading = false
                isSending = false
                return false
            }
            if fileSize > SynapseAPI.maxAttachmentBytes {
                self.error = String(format: NSLocalizedString("chat.error.file_too_large_format", comment: ""), url.lastPathComponent, SynapseAPI.maxAttachmentMB)
                replyTo = capturedReplyTo
                isUploading = false
                isSending = false
                return false
            }

            // --- Bug A.4: security-scoped resource access ---
            // Acquire the security scope before reading, release it in
            // a defer so it's always freed even on throw.
            let didAcquireScope = url.startAccessingSecurityScopedResource()
            defer {
                if didAcquireScope {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            do {
                let data = try Data(contentsOf: url)
                let filename = url.lastPathComponent
                let mime = mimeType(for: url) ?? "application/octet-stream"
                payloads.append((data: data, filename: filename, mimeType: mime))
            } catch {
                self.error = String(format: NSLocalizedString("chat.error.read_file_format", comment: ""), url.lastPathComponent, error.localizedDescription)
                replyTo = capturedReplyTo
                isUploading = false
                isSending = false
                return false
            }
        }

        do {
            let sent = try await api.sendMessageWithFiles(
                text: text,
                files: payloads,
                replyToId: replyId
            )
            appendIfNew(sent)
            lastSeenMessageId = max(lastSeenMessageId, sent.id)
            isOffline = false
            isUploading = false
            await pollForNewMessages()
            isSending = false
            return true
        } catch {
            replyTo = capturedReplyTo
            isUploading = false
            handleSendError(error)
            isSending = false
            return false
        }
    }

    /// Centralised handler for send-path errors. Distinguishes three
    /// cases:
    ///
    /// 1. **Auth errors** (`.unauthorized` / `.notAuthenticated` /
    ///    `.invalidCredentials`): post `.synapseSessionExpired` so
    ///    `AuthManager` logs the user out and routes them to
    ///    `LoginView`. Do NOT surface a generic error alert — the
    ///    logout flow is the user-facing signal.
    /// 2. **Network errors** (`.network`): set `isOffline = true` so
    ///    the chat shows the offline banner; the error alert still
    ///    fires so the user knows their send didn't go through.
    /// 3. **All other errors**: surface via the `error` published
    ///    property as before.
    private func handleSendError(_ error: Error) {
        if isAuthError(error) {
            NotificationCenter.default.post(name: .synapseSessionExpired, object: nil)
            // Don't surface a generic error alert — the logout flow
            // is the user-facing signal that something went wrong.
            return
        }
        if isNetworkError(error) {
            isOffline = true
        }
        self.error = errorMessage(error)
    }

    // MARK: - Polling

    /// Starts an adaptive poll loop that fetches new messages and
    /// refreshes the agent status. Implemented as a structured
    /// `Task` that loops with `Task.sleep` so it is cancellable and
    /// cooperates with SwiftUI's lifecycle. Calling `startPolling`
    /// while a loop is already running is a no-op.
    ///
    /// The poll interval adapts based on user activity (Bug E.5):
    /// - Active (sent a message in the last 60s): 3s
    /// - Idle (no activity for 60s+): 10s
    /// - Background (app not in foreground): 30s
    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            // Loop until the task is cancelled or `self` is released.
            // Each iteration sleeps for the current adaptive interval,
            // then polls. Cancellation is observed via `Task.isCancelled`
            // and the throwing variant of `Task.sleep`.
            while !Task.isCancelled {
                let interval: TimeInterval
                if let self = self {
                    interval = self.isForegrounded
                        ? self.pollInterval
                        : self.backgroundPollInterval
                } else {
                    interval = 3.0
                }
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    // Sleep throws CancellationError on cancel — exit loop.
                    return
                }
                guard let self = self else { return }
                await self.pollForNewMessages()
            }
        }
    }

    /// Stops the poll loop and releases the task handle. Safe to call
    /// when no loop is running.
    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Updates the foreground state for adaptive polling. When the app
    /// moves to the background, the poll interval increases to 30s to
    /// reduce battery drain. When it returns to the foreground, the
    /// interval drops back to 3s (or 10s if idle).
    func setForegrounded(_ foreground: Bool) {
        isForegrounded = foreground
        if foreground {
            // Refresh immediately when returning to foreground to
            // catch up on any messages received during background.
            lastUserActivity = Date()
            Task { await pollForNewMessages() }
        }
    }

    /// Single poll tick. Fetches messages newer than `lastSeenMessageId`,
    /// refreshes unread count and agent status. Errors are silent so
    /// transient network blips don't bother the user.
    ///
    /// **Concurrency model:** The `isPolling` guard prevents overlapping
    /// polls when the network is slow. But unlike the previous
    /// `guard !isPolling else { return }` — which silently dropped any
    /// poll requested while one was in flight (including the post-send
    /// poll from `sendMessage`) — we now set `needsRePoll = true` and the
    /// in-flight poll runs one more iteration after completing. This
    /// ensures a post-send poll is never silently lost.
    ///
    /// **Out-of-order fix:** The previous loop did
    /// `for msg in newMessages where msg.id > lastSeenMessageId`,
    /// which updated `lastSeenMessageId` inside the loop. If the server
    /// returned messages out of order (e.g. `[103, 101, 102]`),
    /// processing `103` first would advance `lastSeenMessageId` past
    /// `101` and `102`, silently dropping them. We now process every
    /// returned message (relying on `appendIfNew` for dedup) and update
    /// `lastSeenMessageId = max(lastSeenMessageId, msg.id)` so the high
    /// water mark never regresses.
    ///
    /// **Bug J10.3 / J11.3:** Distinguishes three error classes instead
    /// of silently swallowing every failure:
    ///   - Auth errors (401) → post `.synapseSessionExpired` and exit
    ///     the loop. The user is logged out and routed to `LoginView`.
    ///   - Network errors (offline, DNS, TLS) → set `isOffline = true`
    ///     so the chat shows an offline banner. The loop continues so
    ///     the moment connectivity returns, the banner clears.
    ///   - All other errors → logged in DEBUG, ignored in RELEASE
    ///     (matches the previous behaviour).
    func pollForNewMessages() async {
        if isPolling {
            // Another poll is in flight. Request a re-poll instead of
            // silently dropping this call. The in-flight poll will pick
            // up the flag after its current iteration and run one more
            // pass to catch whatever this caller wanted.
            needsRePoll = true
            return
        }
        isPolling = true
        defer { isPolling = false }

        repeat {
            // Clear the flag before the fetch. If another caller sets it
            // *during* the await below, we'll loop again after processing.
            needsRePoll = false
            do {
                let sinceId = lastSeenMessageId
                let newMessages = try await api.getChatHistory(sinceId: sinceId, limit: 50)
                // Process every returned message — `appendIfNew` handles
                // dedup via `knownMessageIds`, so we don't need a
                // `where msg.id > lastSeenMessageId` filter (which was
                // buggy when messages arrived out of order).
                for msg in newMessages {
                    appendIfNew(msg)
                    lastSeenMessageId = max(lastSeenMessageId, msg.id)
                }
                // A successful poll means we're back online (if we
                // weren't). Clear the offline banner.
                if isOffline { isOffline = false }
                await refreshUnread()
                await refreshStatus()
            } catch {
                // Cycle K.1: When `stopPolling()` (or `deinit`) cancels
                // this Task, URLSession aborts the in-flight
                // `data(for:)` call with `URLError(.cancelled)`.
                // `SynapseAPI.performRaw` wraps that in
                // `.network(...)`, which the `isNetworkError` branch
                // below would otherwise classify as a transport
                // failure and flip `isOffline = true`. Cancellation is
                // NOT a network failure — bail out before mutating any
                // published state, otherwise the offline banner would
                // briefly appear the next time the user opens the chat
                // (until the next successful poll clears it).
                if Task.isCancelled {
                    return
                }
                if isAuthError(error) {
                    // Bug J11.3: JWT expired mid-session. Trigger the
                    // logout flow and stop polling — there's no point
                    // hammering the server with 401s every 3 s.
                    NotificationCenter.default.post(name: .synapseSessionExpired, object: nil)
                    return
                }
                if isNetworkError(error) {
                    // Bug J10.3: Surface offline state via a banner so
                    // the user understands why new messages aren't
                    // arriving. Don't set `error` — the banner is
                    // non-blocking and the loop continues so the moment
                    // connectivity returns, the banner clears.
                    if !isOffline { isOffline = true }
                } else {
                    // Unknown / unexpected error — log in DEBUG, ignore
                    // in RELEASE (matches the previous behaviour).
                    #if DEBUG
                    print("[ChatViewModel] poll error: \(error)")
                    #endif
                }
            }
            // Honour cancellation from stopPolling()/deinit so the loop
            // exits promptly when the view disappears.
            if Task.isCancelled { break }
        } while needsRePoll
    }

    /// Refreshes the agent status (online / idle / offline).
    ///
    /// Only writes to `chatStatus` when the value actually changes. The
    /// previous unconditional assignment triggered a SwiftUI re-render of
    /// `ChatView` every 3 s (active poll interval) even when the agent's
    /// status was unchanged — visible as constant `body` re-evaluations
    /// in Instruments. `ChatStatus` is `Equatable`, so the comparison is
    /// cheap.
    func refreshStatus() async {
        do {
            let status = try await api.getChatStatus()
            if status != chatStatus {
                self.chatStatus = status
            }
        } catch {
            // Status errors are non-fatal.
            #if DEBUG
            print("[ChatViewModel] status error: \(error)")
            #endif
        }
    }

    /// Refreshes the unread agent message count.
    ///
    /// Only writes to `unreadCount` when the value actually changes —
    /// same rationale as `refreshStatus`. Setting a `@Published` property
    /// to the same value still fires `objectWillChange`, which would
    /// re-render `ChatView` on every 3 s poll tick for no reason.
    func refreshUnread() async {
        do {
            let count = try await api.getUnreadCount()
            if count != unreadCount {
                self.unreadCount = count
            }
        } catch {
            #if DEBUG
            print("[ChatViewModel] unread error: \(error)")
            #endif
        }
    }

    // MARK: - Reply

    func setReply(to message: ChatMessage) {
        replyTo = message
    }

    func cancelReply() {
        replyTo = nil
    }

    /// Clears `replyTo` if the referenced message is no longer in the
    /// `messages` array. This can happen when `loadHistory` replaces the
    /// array with a fresh server response that doesn't include the reply
    /// target — e.g. the message was rotated out of the history window
    /// (older than the most recent 200) or was deleted on the server.
    ///
    /// Without this, the user could end up looking at a reply-preview bar
    /// pointing at a message that no longer exists, and the next send
    /// would forward a stale `reply_to_id` to the backend.
    private func pruneStaleReplyTo() {
        guard let replyTo = replyTo else { return }
        if !knownMessageIds.contains(replyTo.id) {
            self.replyTo = nil
        }
    }

    // MARK: - File download / preview

    /// Downloads a file attachment and prepares it for in-app preview.
    /// Sets `downloadingFile` while the network request is in flight
    /// (drives a loading overlay in the view), then sets `previewItem`
    /// on success so the view can present a QuickLook / system preview.
    /// Errors surface through the existing `error` property.
    func openFile(_ file: ChatFile) {
        guard downloadingFile == nil else { return }  // prevent duplicate taps
        downloadingFile = file
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let localURL = try await self.downloadManager.downloadAndCache(file)
                self.previewItem = PreviewItem(url: localURL)
            } catch {
                self.error = String(format: NSLocalizedString("chat.error.open_file_format", comment: ""), file.filename, error.localizedDescription)
            }
            self.downloadingFile = nil
        }
    }

    // MARK: - Helpers

    /// Appends a message only if its id is not already present, then
    /// inserts it at the correct sorted position to keep the array in
    /// stable id order. Uses `knownMessageIds` for O(1) duplicate
    /// detection.
    ///
    /// **Performance:** The previous implementation did
    /// `messages.append(message); messages.sort(by:)` — O(N log N)
    /// comparisons per append. With ~200 messages and a 3 s poll
    /// interval, that's a measurable CPU hit on older devices. The new
    /// implementation uses a fast-path O(1) append when the new message's
    /// id is greater than the current last (the common case for both
    /// polling and sending), and falls back to a binary-search insert
    /// (O(log N) comparisons + O(N) array shift) for the rare
    /// out-of-order case.
    ///
    /// Marked `internal` (not `private`) so `@testable import` tests can
    /// exercise the insert-ordering logic directly without going through
    /// the network layer.
    func appendIfNew(_ message: ChatMessage) {
        if knownMessageIds.contains(message.id) { return }
        knownMessageIds.insert(message.id)

        // Fast path: append at the end when the new id is greater than
        // the current last (or the array is empty). Covers >99% of
        // real-world appends.
        if messages.isEmpty || (messages.last?.id ?? 0) < message.id {
            messages.append(message)
            return
        }

        // Slow path: binary-search for the insertion point and insert.
        // Used when messages arrive out of order (rare, but possible if
        // the backend serves history from a read replica with eventual
        // consistency).
        var lo = 0, hi = messages.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if messages[mid].id < message.id {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        messages.insert(message, at: lo)
    }

    /// Translates an Error into a user-facing message.
    ///
    /// `SynapseAPI.performRaw` wraps every transport-level `URLError` into
    /// `SynapseAPIError.network(String)` before re-throwing, so by the time
    /// an error reaches this function it is *always* a `SynapseAPIError`.
    /// The previous `if let urlError = error as? URLError` branch was
    /// unreachable dead code — the friendly "No internet connection" and
    /// "Request timed out" messages were never shown.
    ///
    /// The fix extracts the URLError case from the `.network(String)`
    /// payload by string-matching the localised description, because
    /// `SynapseAPIError.network` discards the original error. A cleaner
    /// fix would be to add an `.network(URLError)` case to the enum, but
    /// that's a breaking API change deferred to a follow-up.
    ///
    /// Marked `internal` (not `private`) so unit tests can call it
    /// directly without having to trigger a real network error.
    func errorMessage(_ error: Error) -> String {
        if let apiError = error as? SynapseAPIError {
            // Map known network-condition strings to friendly messages.
            // The mapping is based on `URLError.LocalizedDescription`
            // outputs which are stable across iOS versions.
            if case .network(let msg) = apiError {
                let lower = msg.lowercased()
                if lower.contains("not connected") || lower.contains("no network") {
                    return NSLocalizedString("chat.error.no_internet", comment: "")
                }
                if lower.contains("timed out") {
                    return NSLocalizedString("chat.error.timeout", comment: "")
                }
                if lower.contains("offline") {
                    return NSLocalizedString("chat.error.no_internet", comment: "")
                }
            }
            return apiError.errorDescription ?? error.localizedDescription
        }
        // Fallback for errors that bypass SynapseAPI (currently none in
        // practice, but defensive programming).
        return error.localizedDescription
    }

    /// Best-effort MIME type lookup for a file URL using UTType.
    private func mimeType(for url: URL) -> String? {
        let ext = url.pathExtension
        guard !ext.isEmpty else { return nil }
        if let utType = UTType(filenameExtension: ext) {
            return utType.preferredMIMEType ?? "application/octet-stream"
        }
        return "application/octet-stream"
    }

    // MARK: - Error classification (Bug J10/J11)

    /// Returns `true` when the error indicates the JWT has been
    /// rejected (HTTP 401, missing token, invalid credentials). Such
    /// errors are not transient — the user MUST re-authenticate.
    ///
    /// Used by `pollForNewMessages` and `handleSendError` to trigger
    /// the `.synapseSessionExpired` → `AuthManager.logout()` flow
    /// instead of silently retrying forever against an expired token.
    ///
    /// Marked `internal` so `@testable import` tests can verify the
    /// classification without triggering a real 401.
    func isAuthError(_ error: Error) -> Bool {
        guard let apiError = error as? SynapseAPIError else { return false }
        return apiError.requiresReauth
    }

    /// Returns `true` when the error is a transport-level failure
    /// (offline, DNS, TLS, timeout) rather than an HTTP-layer
    /// response. Such errors are transient — the next poll tick will
    /// likely succeed once connectivity returns.
    ///
    /// Used by `pollForNewMessages` to flip `isOffline = true` so the
    /// chat shows an offline banner, and by `handleSendError` to
    /// surface the same banner after a failed send.
    ///
    /// Marked `internal` for test access.
    func isNetworkError(_ error: Error) -> Bool {
        guard let apiError = error as? SynapseAPIError else { return false }
        if case .network = apiError { return true }
        return false
    }
}
