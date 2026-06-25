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
import Combine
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

    // MARK: - Private

    private let api: SynapseAPI
    private var pollTimer: Timer?
    private var lastSeenMessageId: Int = 0

    /// Interval in seconds between poll calls (spec: alle 3 Sekunden).
    private let pollInterval: TimeInterval = 3.0

    // MARK: - Init

    /// `api` is injectable so unit tests can attach a mock `URLSession`
    /// via `SynapseAPI(session:)`. Production callers should use the
    /// default (`SynapseAPI()`).
    init(api: SynapseAPI = SynapseAPI()) {
        self.api = api
    }

    deinit {
        pollTimer?.invalidate()
    }

    // MARK: - History

    /// Fetches the most recent chat history from the server and
    /// replaces the in-memory `messages` array.
    func loadHistory() async {
        isLoading = true
        error = nil
        do {
            let history = try await api.getChatHistory(limit: 200)
            // API returns oldest-first; ensure stable order by id.
            self.messages = history.sorted(by: { $0.id < $1.id })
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
    func sendFiles(_ text: String, _ files: [URL]) async {
        guard !files.isEmpty else {
            await sendMessage(text)
            return
        }
        guard !isSending else { return }

        isSending = true
        error = nil

        let replyId = replyTo?.id
        replyTo = nil

        // Read each URL into memory and pair it with its filename + MIME.
        // We use `[(data: Data, filename: String, mimeType: String)]` to
        // match SynapseAPI.sendMessageWithFiles' signature exactly.
        var payloads: [(data: Data, filename: String, mimeType: String)] = []
        for url in files {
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

    /// Starts a 3-second poll loop that fetches new messages and
    /// refreshes the agent status. Uses a `Timer` scheduled on the
    /// main run loop so it cooperates with SwiftUI's lifecycle.
    func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.pollForNewMessages()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    /// Stops the poll loop and releases the timer.
    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Single poll tick. Fetches messages newer than `lastSeenMessageId`,
    /// refreshes unread count and agent status. Errors are silent so
    /// transient network blips don't bother the user.
    func pollForNewMessages() async {
        guard !isLoading else { return }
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

    // MARK: - Helpers

    /// Appends a message only if its id is not already present, then
    /// re-sorts to keep the array in stable id order.
    private func appendIfNew(_ message: ChatMessage) {
        if messages.contains(where: { $0.id == message.id }) { return }
        messages.append(message)
        messages.sort(by: { $0.id < $1.id })
    }

    /// Translates an Error into a user-facing message. Maps
    /// `SynapseAPIError` cases to friendly strings.
    private func errorMessage(_ error: Error) -> String {
        if let apiError = error as? SynapseAPIError {
            return apiError.errorDescription ?? error.localizedDescription
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return "No internet connection."
            case .timedOut:
                return "Request timed out. Please try again."
            default:
                return "Network error: \(urlError.localizedDescription)"
            }
        }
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
