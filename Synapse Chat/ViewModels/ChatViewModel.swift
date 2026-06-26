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
    private var isPolling = false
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

    /// Fetches the most recent chat history from the server and
    /// replaces the in-memory `messages` array.
    func loadHistory() async {
        isLoading = true
        error = nil
        lastUserActivity = Date()
        do {
            let history = try await api.getChatHistory(limit: 200)
            // API returns oldest-first; ensure stable order by id.
            self.messages = history.sorted(by: { $0.id < $1.id })
            self.knownMessageIds = Set(self.messages.map(\.id))
            if let last = messages.last {
                self.lastSeenMessageId = last.id
            }
            await refreshUnread()
            await refreshStatus()
        } catch {
            self.error = errorMessage(error)
        }
        isLoading = false
    }

    // MARK: - Send

    /// Sends a plain text message. The shared `SynapseAPI.sendMessage`
    /// returns the persisted message which we append to `messages`.
    func sendMessage(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !isSending else { return }

        isSending = true
        error = nil
        lastUserActivity = Date()

        let replyId = replyTo?.id
        replyTo = nil

        do {
            let sent = try await api.sendMessage(
                content: trimmed,
                replyToId: replyId
            )
            appendIfNew(sent)
            lastSeenMessageId = max(lastSeenMessageId, sent.id)
            // Pull any new agent replies that came in while sending.
            await pollForNewMessages()
        } catch {
            self.error = errorMessage(error)
        }
        isSending = false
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
    func sendFiles(_ text: String, _ files: [URL]) async {
        guard !files.isEmpty else {
            await sendMessage(text)
            return
        }
        guard !isSending else { return }

        isSending = true
        error = nil
        lastUserActivity = Date()

        let replyId = replyTo?.id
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
                self.error = "Could not read file \(url.lastPathComponent): \(error.localizedDescription)"
                isSending = false
                return
            }
            if fileSize > SynapseAPI.maxAttachmentBytes {
                self.error = "File '\(url.lastPathComponent)' is too large (max \(SynapseAPI.maxAttachmentMB) MB)."
                isSending = false
                return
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
                self.error = "Could not read file \(url.lastPathComponent): \(error.localizedDescription)"
                isSending = false
                return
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
            await pollForNewMessages()
        } catch {
            self.error = errorMessage(error)
        }
        isSending = false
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
    /// The `isPolling` guard prevents overlapping polls when the network
    /// is slow: if a previous tick is still in flight (e.g. the API call
    /// takes longer than the 3 s interval), subsequent ticks are skipped
    /// until it finishes. This replaces the previous `!isLoading` guard,
    /// which incorrectly suppressed legitimate polls during the initial
    /// history load (e.g. when `sendMessage` triggered a post-send poll
    /// while `loadHistory` was still running).
    func pollForNewMessages() async {
        guard !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        do {
            let sinceId = lastSeenMessageId
            let newMessages = try await api.getChatHistory(sinceId: sinceId, limit: 50)
            for msg in newMessages where msg.id > lastSeenMessageId {
                appendIfNew(msg)
                lastSeenMessageId = msg.id
            }
            await refreshUnread()
            await refreshStatus()
        } catch {
            // Polling errors should not disrupt the user.
            #if DEBUG
            print("[ChatViewModel] poll error: \(error)")
            #endif
        }
    }

    /// Refreshes the agent status (online / idle / offline).
    func refreshStatus() async {
        do {
            let status = try await api.getChatStatus()
            self.chatStatus = status
        } catch {
            // Status errors are non-fatal.
            #if DEBUG
            print("[ChatViewModel] status error: \(error)")
            #endif
        }
    }

    /// Refreshes the unread agent message count.
    func refreshUnread() async {
        do {
            let count = try await api.getUnreadCount()
            self.unreadCount = count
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
                self.error = "Could not open \(file.filename): \(error.localizedDescription)"
            }
            self.downloadingFile = nil
        }
    }

    // MARK: - Helpers

    /// Appends a message only if its id is not already present, then
    /// re-sorts to keep the array in stable id order. Uses `knownMessageIds`
    /// for O(1) duplicate detection instead of scanning the array.
    private func appendIfNew(_ message: ChatMessage) {
        if knownMessageIds.contains(message.id) { return }
        knownMessageIds.insert(message.id)
        messages.append(message)
        messages.sort(by: { $0.id < $1.id })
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
                    return "No internet connection."
                }
                if lower.contains("timed out") {
                    return "Request timed out. Please try again."
                }
                if lower.contains("offline") {
                    return "No internet connection."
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
}
