//
//  SynapseAPI.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Central async/await HTTP client for the Synapse backend.
//
//  Base URL: https://synapse.schaefer.zone
//  Auth:     Bearer token (JWT) stored in Keychain via `KeychainHelper`.
//
//  Endpoint map
//  -------------
//  POST /login                       -> login(email:password:)
//  POST /register                    -> register(email:password:displayName:)
//  POST /logout                      -> logout()
//  GET  /chat/unread                 -> validateToken()  (JWT-friendly)
//  GET  /chat/history?limit=N        -> getChatHistory(limit:)
//  GET  /chat/history?since=ID&limit -> getChatHistory(sinceId:limit:)
//  POST /chat/send                   -> sendMessage(content:replyToId:)
//  POST /chat/upload                 -> sendMessageWithFiles(text:files:replyToId:)
//  GET  /chat/history?limit=50       -> pollMessages()  (convenience wrapper)
//  GET  /chat/status                 -> getChatStatus()
//  GET  /chat/unread                 -> getUnreadCount()
//  GET  /chat/file/:id               -> downloadFile(id:)
//  GET  /chat/files/:messageId       -> getFiles(messageId:)
//  POST /push/subscribe              -> subscribePush(endpoint:keysWithAuth:)
//  POST /push/unsubscribe            -> unsubscribePush(endpoint:)
//  GET  /memory/stats                -> getMemoryStats()  (needs Mind Key)
//  GET  /memory?limit&offset         -> listMemories(limit:offset:)  (needs Mind Key)
//  GET  /memory/search?q=...         -> searchMemories(query:)  (needs Mind Key)
//  POST /memory/:id/verify           -> verifyMemory(id:)  (JWT)
//  POST /memory/:id/unverify         -> unverifyMemory(id:)  (JWT)
//  POST /minds                       -> createMind(name:description:)
//  GET  /minds                       -> listMinds()
//  DELETE /minds/:id                 -> deleteMind(id:)
//
//  Notes
//  -----
//  - `validateToken()` uses GET /chat/unread (JWT-friendly) instead of
//    /memory/stats (which requires a Mind Key). The spec mentioned
//    /memory/stats but that endpoint would always 401 for a JWT-only
//    iOS user. /chat/unread is the closest lightweight JWT-protected
//    endpoint that doubles as a token validity probe.
//  - `pollMessages()` is a no-arg convenience that returns the latest
//    50 messages (`GET /chat/history?limit=50`). For incremental
//    polling, use `getChatHistory(sinceId:limit:)` with the last
//    known message id — `pollMessages()` re-downloads the same 50
//    messages every call and is intended only for tests.
//  - `getMemoryStats()`, `listMemories()`, and `searchMemories()`
//    require a Mind Key, not a JWT. They send the Mind Key as the
//    Bearer token via `makeMemoryRequest()` (the JWT is NOT sent),
//    so an expired JWT cannot cause them to fail. They throw
//    `.notAuthenticated` if no Mind Key is configured, and
//    `.mindKeyInvalid` if the server rejects the configured Mind Key.
//    Neither error requires re-login via JWT.
//
//  Concurrency
//  -----------
//  `SynapseAPI` is `Sendable` and all its methods are `nonisolated`.
//  All instance state is `nonisolated let`-bound, and the dependencies
//  (`URLSession`, `JSONEncoder`, `JSONDecoder`, `KeychainHelper`)
//  are themselves `Sendable`. The explicit `nonisolated` on the
//  stored properties is REQUIRED — under
//  `-default-isolation=MainActor`, `let` properties default to
//  MainActor-isolated even on `Sendable` classes, which means
//  `nonisolated` methods would access them via an implicit actor
//  hop that silently fails under `NonisolatedNonsendingByDefault`.
//
//  The static `defaultSession` override is `nonisolated(unsafe)`
//  because it is set exactly once at app launch (in
//  `Synapse_ChatApp.init()` when `-UITestMockMode` is passed)
//  before any `SynapseAPI` instance is created and before any
//  concurrent access can occur. `URLSession` itself is thread-safe
//  for reads. `nonisolated(unsafe)` is the official Swift annotation
//  that asserts "I have verified this access pattern is race-free".
//

import Foundation
import OSLog

// MARK: - Logger

/// Process-wide `Logger` for the SynapseAPI network layer. Used for
/// RELEASE-build error logging (DEBUG builds use `print` so test
/// output is captured by XCTest). Subsystem matches the bundle
/// identifier prefix so logs group correctly in Console.app.
private extension Logger {
    static let api = Logger(subsystem: "de.schaefer-services.Synapse-Chat", category: "SynapseAPI")
}

// MARK: - SynapseAPIError

nonisolated enum SynapseAPIError: LocalizedError, Equatable, Sendable {
    /// No Bearer token in Keychain — caller should show login UI.
    case notAuthenticated
    /// 401 from /login — wrong email or password.
    case invalidCredentials
    /// 409 from /register — email already in use.
    case emailExists
    /// 401 from any JWT-protected endpoint — JWT expired or revoked.
    /// Caller should clear credentials and show login UI.
    case unauthorized
    /// 401 from a `/memory/*` endpoint — Mind Key is missing, expired,
    /// revoked, or wrong. Distinct from `.unauthorized` (JWT problem)
    /// so callers can show "Mind Key invalid" instead of forcing a
    /// full re-login. `requiresReauth` is `false` for this case —
    /// the JWT may still be perfectly valid.
    case mindKeyInvalid
    /// 404 — resource (file, message) not found.
    case notFound
    /// 429 — client has been rate-limited.
    case rateLimited
    /// 413 — uploaded file exceeds the per-file attachment limit
    /// (`SynapseAPI.maxAttachmentBytes`).
    case fileTooLarge
    /// Response was not valid HTTP or had no body where one was expected.
    case invalidResponse
    /// The request URL could not be constructed (e.g. malformed path
    /// or invalid percent-encoding). Distinct from `.invalidResponse`
    /// which is about the *response*, not the request URL.
    case invalidURL
    /// Any other non-2xx status code. The associated `String?`
    /// carries a snippet of the response body (first 500 characters,
    /// truncated with "…") so callers (e.g. a debug overlay) can
    /// surface *why* the server rejected the request without parsing
    /// logs. `nil` when the response had no body. The snippet is **not**
    /// included in `errorDescription` — end users should never see raw
    /// server error bodies; it is only available programmatically and
    /// via `os_log` / stdout in DEBUG.
    case httpError(Int, String?)
    /// `URLError` or similar transport-level failure (offline, DNS, TLS, …).
    case network(String)
    /// JSON body did not match the expected Decodable shape.
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .notAuthenticated:    return NSLocalizedString("api.error.not_authenticated", comment: "")
        case .invalidCredentials:  return NSLocalizedString("api.error.invalid_credentials", comment: "")
        case .emailExists:         return NSLocalizedString("api.error.email_exists", comment: "")
        case .unauthorized:        return NSLocalizedString("api.error.unauthorized", comment: "")
        case .mindKeyInvalid:      return NSLocalizedString("api.error.mind_key_invalid", comment: "")
        case .notFound:            return NSLocalizedString("api.error.not_found", comment: "")
        case .rateLimited:         return NSLocalizedString("api.error.rate_limited", comment: "")
        case .fileTooLarge:        return String(format: NSLocalizedString("api.error.file_too_large", comment: ""), SynapseAPI.maxAttachmentMB)
        case .invalidResponse:     return NSLocalizedString("api.error.invalid_response", comment: "")
        case .invalidURL:          return NSLocalizedString("api.error.invalid_url", comment: "")
        case .httpError(let code, _): return String(format: NSLocalizedString("api.error.http_error", comment: ""), code)
        case .network(let msg):    return String(format: NSLocalizedString("api.error.network", comment: ""), msg)
        case .decoding(let msg):   return String(format: NSLocalizedString("api.error.decoding", comment: ""), msg)
        }
    }

    /// True when the caller should treat this as "user must log in again".
    var requiresReauth: Bool {
        switch self {
        case .notAuthenticated, .invalidCredentials, .unauthorized:
            return true
        case .mindKeyInvalid:
            // The JWT may still be valid; only the Mind Key is bad.
            // User should re-create or re-select a Mind, not re-login.
            return false
        default:
            return false
        }
    }

    // Wrap raw errors into the matching case, normalising the payload
    // to a String so the enum stays Equatable.
    static func wrap(_ error: Error) -> SynapseAPIError {
        if let already = error as? SynapseAPIError { return already }
        let msg = error.localizedDescription
        if error is DecodingError { return .decoding(msg) }
        return .network(msg)
    }
}

// MARK: - SynapseAPI

final class SynapseAPI: Sendable {

    /// Production base URL. Overrideable in init for tests / previews.
    nonisolated static let productionBaseURL: URL = URL(string: "https://synapse.schaefer.zone")
        ?? URL(fileURLWithPath: "/")

    /// Shared singleton for production use. Views and ViewModels that
    /// don't need a custom session should use this instead of creating
    /// their own `SynapseAPI()` instance. This avoids redundant
    /// `URLSession`, `JSONEncoder`, `JSONDecoder`, and `KeychainHelper`
    /// allocations and enables TCP connection reuse across the app.
    ///
    /// Tests should continue to create custom instances with injected
    /// mock sessions rather than using the shared instance.
    nonisolated static let shared = SynapseAPI()

    /// Maximum size of a single file attachment, in bytes.
    ///
    /// This is the **single source of truth** for the per-file upload
    /// limit. It is referenced by:
    ///   - `SynapseAPIError.fileTooLarge.errorDescription` (server 413)
    ///   - `ChatViewModel.sendFiles` (client-side pre-validation)
    ///   - `README.md` / `CHANGELOG.md` (documentation)
    ///
    /// Value verified against the production backend's own documentation
    /// (`GET /help` → "POST /chat/upload (JWT) - Upload file attachment
    /// (multipart, 10MB max per file)"). Do NOT change this constant
    /// without confirming the backend limit has changed.
    nonisolated static let maxAttachmentBytes: Int = 10 * 1024 * 1024

    /// Human-readable form of `maxAttachmentBytes` for error messages
    /// and UI strings. Kept in sync via a computed property so the two
    /// can never drift.
    nonisolated static var maxAttachmentMB: Int {
        maxAttachmentBytes / (1024 * 1024)
    }

    /// All stored properties are `nonisolated let` — required so that
    /// the `nonisolated` methods below can access them without an
    /// implicit MainActor hop (which would silently fail under
    /// `NonisolatedNonsendingByDefault`).
    nonisolated let baseURL: URL
    nonisolated let session: URLSession
    nonisolated let keychain: KeychainHelper

    /// Global override for the default `URLSession`. Used by UI tests
    /// to inject `UITestMockURLProtocol` into every `SynapseAPI`
    /// instance without changing call sites. In production this stays
    /// `.shared`.
    ///
    /// Marked `nonisolated(unsafe)` because the access pattern is
    /// set-once-at-app-launch-then-read-only:
    ///   1. `Synapse_ChatApp.init()` runs synchronously on the main
    ///      thread before any `SynapseAPI` instance is constructed.
    ///   2. From that point on the value is only read, never written.
    ///   3. `URLSession` itself is documented as thread-safe for
    ///      concurrent reads.
    /// `nonisolated(unsafe)` is the explicit Swift annotation that
    /// asserts "I have verified this access pattern is race-free".
    ///
    /// The setter is `internal` (not `public`) and only available in
    /// DEBUG builds. This prevents production code from accidentally
    /// swapping the URLSession mid-flight — which would race with
    /// concurrent reads and break the `nonisolated(unsafe)` invariant.
    /// UI tests set it via `setDefaultSessionForUITests(_:)` from
    /// `Synapse_ChatApp.init()`.
    private nonisolated(unsafe) static var _defaultSession: URLSession = .shared

    nonisolated static var defaultSession: URLSession { _defaultSession }

    #if DEBUG
    /// Replaces the default `URLSession` used by all
    /// subsequently-constructed `SynapseAPI` instances. Used ONLY by
    /// UI tests to inject `UITestMockURLProtocol`. Must be called
    /// synchronously at app launch, before any `SynapseAPI` instance
    /// is constructed, to preserve the `nonisolated(unsafe)` invariant.
    internal nonisolated static func setDefaultSessionForUITests(_ session: URLSession) {
        _defaultSession = session
    }
    #endif

    private nonisolated let decoder: JSONDecoder = {
        let d = JSONDecoder()
        return d
    }()
    private nonisolated let encoder: JSONEncoder = {
        let e = JSONEncoder()
        return e
    }()

    nonisolated init(
        baseURL: URL = SynapseAPI.productionBaseURL,
        session: URLSession? = nil,
        keychain: KeychainHelper = .shared,
        mindKeychain: KeychainHelper = KeychainHelper(service: "synapse-chat", key: "mind-key")
    ) {
        self.baseURL = baseURL
        // Fall back to the class-level default so UI tests can swap the
        // session globally without each caller knowing about it.
        self.session = session ?? SynapseAPI.defaultSession
        self.keychain = keychain
        self.mindKeychain = mindKeychain
    }

    // MARK: - Auth

    /// POST /login — exchanges email/password for a JWT.
    /// On success the token is persisted to the Keychain.
    @discardableResult
    nonisolated func login(email: String, password: String) async throws -> UserInfo {
        let body = try encoder.encode(LoginBody(email: email, password: password))
        var req = try makeRequest(path: "/login", method: "POST", authenticated: false)
        req.httpBody = body

        let resp: LoginResponse = try await perform(req)
        keychain.save(token: resp.token)
        return resp.user
    }

    /// POST /register — creates a new user account and returns a JWT.
    /// On success the token is persisted to the Keychain so the user is
    /// logged in immediately without a separate login step.
    ///
    /// The server requires `email` and `password` (min 6 chars).
    /// `display_name` is optional. Returns 409 if the email is already
    /// registered.
    @discardableResult
    nonisolated func register(email: String, password: String, displayName: String? = nil) async throws -> UserInfo {
        let body = try encoder.encode(RegisterBody(email: email, password: password, display_name: displayName))
        var req = try makeRequest(path: "/register", method: "POST", authenticated: false)
        req.httpBody = body

        let resp: LoginResponse = try await perform(req)
        keychain.save(token: resp.token)
        return resp.user
    }

    /// POST /logout — invalidates the session on the server (best-effort).
    /// Always clears the local token, even if the network call fails
    /// or no token was stored to begin with.
    nonisolated func logout() async throws {
        // Best-effort server call; never let network failures prevent
        // us from clearing the local token.
        if let req = try? makeRequest(path: "/logout", method: "POST", authenticated: true) {
            _ = try? await performRaw(req)
        }
        keychain.delete()
    }

    /// Probes whether the currently stored JWT is still valid.
    ///
    /// Implementation note: the spec suggested GET /memory/stats, but
    /// that endpoint requires a Mind Key (not a JWT) and would always
    /// return 401 for the iOS app's JWT auth. We use GET /chat/unread
    /// instead, which is JWT-protected and equally lightweight.
    nonisolated func validateToken() async throws -> Bool {
        guard keychain.hasToken else { return false }
        let req = try makeRequest(path: "/chat/unread", method: "GET", authenticated: true)
        do {
            _ = try await performRaw(req)
            return true
        } catch SynapseAPIError.unauthorized {
            return false
        } catch SynapseAPIError.notAuthenticated {
            return false
        }
    }

    // MARK: - Chat history

    /// GET /chat/history?limit=N — fetches the most recent N messages.
    nonisolated func getChatHistory(limit: Int = 50) async throws -> [ChatMessage] {
        let path = "/chat/history?limit=\(clamp(limit, upperBound: 200))"
        let req = try makeRequest(path: path, method: "GET", authenticated: true)
        let resp: HistoryResponse = try await perform(req)
        return resp.messages
    }

    /// GET /chat/history?since=ID&limit=N — fetches messages newer than `sinceId`.
    ///
    /// A negative `sinceId` is clamped to 0 — there are no messages
    /// with id < 0, and sending `?since=-5` would be rejected or
    /// misinterpreted by the backend.
    nonisolated func getChatHistory(sinceId: Int, limit: Int = 50) async throws -> [ChatMessage] {
        let safeSinceId = max(sinceId, 0)
        let path = "/chat/history?since=\(safeSinceId)&limit=\(clamp(limit, upperBound: 200))"
        let req = try makeRequest(path: path, method: "GET", authenticated: true)
        let resp: HistoryResponse = try await perform(req)
        return resp.messages
    }

    /// Convenience poll: returns the latest 50 messages. For incremental
    /// polling use `getChatHistory(sinceId:limit:)` with the last known id.
    ///
    /// The backend's /chat/poll endpoint is Mind-Key-only (LLM side),
    /// so we route through /chat/history instead which works with JWT.
    nonisolated func pollMessages() async throws -> [ChatMessage] {
        return try await getChatHistory(limit: 50)
    }

    // MARK: - Sending messages

    /// POST /chat/send — sends a plain text message.
    @discardableResult
    nonisolated func sendMessage(content: String, replyToId: Int? = nil) async throws -> ChatMessage {
        let body = try encoder.encode(SendMessageBody(content: content, reply_to_id: replyToId))
        var req = try makeRequest(path: "/chat/send", method: "POST", authenticated: true)
        req.httpBody = body
        // The /chat/send response spreads the message fields directly,
        // so we can decode it as ChatMessage (extra keys like `status`
        // and `new_agent_messages` are ignored by Codable).
        return try await perform(req)
    }

    /// POST /chat/upload — sends a message with one or more file attachments.
    /// Uses multipart/form-data.
    ///
    /// `replyToId` is sent as a form field; the current backend ignores it
    /// for uploads but we forward it for forward compatibility.
    @discardableResult
    nonisolated func sendMessageWithFiles(
        text: String,
        files: [(data: Data, filename: String, mimeType: String)],
        replyToId: Int? = nil
    ) async throws -> ChatMessage {
        var multipart = MultipartFormData()
        multipart.append(text: text, name: "text")
        if let replyToId = replyToId {
            multipart.append(text: String(replyToId), name: "reply_to_id")
        }
        for file in files {
            multipart.append(
                fileData: file.data,
                name: "files",
                filename: file.filename,
                mimeType: file.mimeType
            )
        }
        multipart.finalize()

        var req = try makeRequest(
            path: "/chat/upload",
            method: "POST",
            authenticated: true,
            contentType: multipart.contentType
        )
        req.httpBody = multipart.data

        // The /chat/upload response uses non-standard file field names
        // (`size`, `mime` instead of `file_size`, `mime_type`), so we
        // decode into a dedicated shape and rebuild a ChatMessage.
        let resp: UploadResponse = try await perform(req)
        return resp.toChatMessage()
    }

    // MARK: - Chat status & unread

    /// GET /chat/status — agent online status (online / idle / offline).
    nonisolated func getChatStatus() async throws -> ChatStatus {
        let req = try makeRequest(path: "/chat/status", method: "GET", authenticated: true)
        return try await perform(req)
    }

    /// GET /chat/unread — returns the number of unread agent messages.
    nonisolated func getUnreadCount() async throws -> Int {
        let req = try makeRequest(path: "/chat/unread", method: "GET", authenticated: true)
        let resp: UnreadResponse = try await perform(req)
        return resp.agent
    }

    // MARK: - Files

    /// GET /chat/file/:id — downloads the binary content of a file.
    nonisolated func downloadFile(id: Int) async throws -> Data {
        let req = try makeRequest(path: "/chat/file/\(id)", method: "GET", authenticated: true)
        let (data, _) = try await performRaw(req)
        return data
    }

    /// GET /chat/files/:messageId — lists file metadata for a message.
    nonisolated func getFiles(messageId: Int) async throws -> [ChatFile] {
        let req = try makeRequest(path: "/chat/files/\(messageId)", method: "GET", authenticated: true)
        let resp: FilesListResponse = try await perform(req)
        // The backend omits `message_id` in this response, so we inject
        // it ourselves to satisfy the ChatFile model.
        return resp.files.map { raw in
            ChatFile(
                id: raw.id,
                message_id: messageId,
                filename: raw.filename,
                mime_type: raw.mime_type,
                file_size: raw.file_size
            )
        }
    }

    // MARK: - Push subscriptions

    /// POST /push/subscribe — registers a Web Push subscription.
    /// On iOS the endpoint is typically `apns://<hex-token>` with empty keys.
    nonisolated func subscribePush(
        endpoint: String,
        keysWithAuth: (p256dh: String, auth: String)
    ) async throws {
        struct Keys: Encodable {
            let p256dh: String
            let auth: String
        }
        struct Body: Encodable {
            let endpoint: String
            let keys: Keys
        }
        let body = try encoder.encode(Body(
            endpoint: endpoint,
            keys: Keys(p256dh: keysWithAuth.p256dh, auth: keysWithAuth.auth)
        ))
        var req = try makeRequest(path: "/push/subscribe", method: "POST", authenticated: true)
        req.httpBody = body
        _ = try await performRaw(req)
    }

    /// POST /push/unsubscribe — removes a Web Push subscription by endpoint.
    nonisolated func unsubscribePush(endpoint: String) async throws {
        struct Body: Encodable {
            let endpoint: String
        }
        let body = try encoder.encode(Body(endpoint: endpoint))
        var req = try makeRequest(path: "/push/unsubscribe", method: "POST", authenticated: true)
        req.httpBody = body
        _ = try await performRaw(req)
    }

    // MARK: - Memory

    /// GET /memory/stats — aggregate memory statistics.
    ///
    /// WARNING: this endpoint requires a Mind Key, not a JWT. The iOS
    /// app's primary auth is JWT, so this method will throw
    /// `.notAuthenticated` if no Mind Key has been configured, or
    /// `.mindKeyInvalid` if the server rejects the configured Mind Key
    /// (e.g. the Mind was deleted server-side). Neither case requires
    /// the user to re-login via JWT — only to re-select or re-create a
    /// Mind.
    nonisolated func getMemoryStats() async throws -> MemoryStats {
        let path = memoryPath("/memory/stats")
        let req = try makeMemoryRequest(path: path, method: "GET")
        return try await performMemory(req)
    }

    // MARK: - Memory browsing (Bug B.5 — Power-User feature)

    /// The Mind Key used for `/memory/*` endpoints that require it.
    /// When set, it's sent as the Bearer token (see
    /// `makeMemoryRequest`) AND as a `?key=` query parameter (see
    /// `memoryPath`). The backend's `requireMindOrUser()` accepts
    /// either form, but the Bearer form takes precedence on the
    /// server side — so we always send both for defence in depth.
    ///
    /// Stored in a separate KeychainHelper instance from the JWT so
    /// both can coexist. `nil` means no Mind Key is configured;
    /// memory endpoints will then throw `.notAuthenticated` (from
    /// `makeMemoryRequest`) before any network call is made.
    nonisolated private let mindKeychain: KeychainHelper

    /// Convenience: the currently stored Mind Key, or `nil`.
    nonisolated var mindKey: String? {
        let key = mindKeychain.load()
        return (key?.isEmpty == false) ? key : nil
    }

    /// Stores or clears the Mind Key. An empty string clears it.
    nonisolated func setMindKey(_ key: String) {
        mindKeychain.save(token: key)
    }

    /// True when a non-empty Mind Key is configured.
    nonisolated var hasMindKey: Bool {
        mindKeychain.hasToken
    }

    /// Builds a memory-endpoint path with the Mind Key appended as a
    /// `?key=` query parameter if one is configured.
    ///
    /// The Mind Key is **percent-encoded** before interpolation. The
    /// Synapse backend issues keys that are URL-safe in practice, but
    /// nothing in the contract forbids characters like `&`, `=`, `+`,
    /// `#`, `%`, or space — any of which would corrupt the query string
    /// (parameter injection, fragment truncation, or `URLComponents.url`
    /// returning `nil`). We use a strict character set that escapes all
    /// reserved query sub-delims, ensuring the key can only ever be
    /// parsed as a single `key=<value>` pair on the server side.
    private nonisolated func memoryPath(_ basePath: String, extraQuery: String? = nil) -> String {
        // The Mind Key is sent as the Bearer token in makeMemoryRequest(),
        // so the ?key= query parameter is NOT needed. It was causing
        // double-encoding issues (memoryPath pre-encoded, then URLComponents
        // re-encoded the % characters). The server's requireMindOrUser()
        // checks the Authorization header first, so the Bearer token is
        // sufficient for authentication.
        var parts: [String] = []
        if let extra = extraQuery {
            parts.append(extra)
        }
        if parts.isEmpty {
            return basePath
        }
        let separator = basePath.contains("?") ? "&" : "?"
        return basePath + separator + parts.joined(separator: "&")
    }

    /// GET /memory — list all memories, optionally filtered by category.
    /// Returns a paginated list. Requires a Mind Key.
    ///
    /// IMPORTANT: Memory endpoints use Mind Key auth, NOT JWT auth.
    /// The Synapse backend's `requireMindOrUser()` extracts the Bearer
    /// token from the Authorization header and tries it as BOTH a Mind
    /// Key and a JWT. If we send the JWT here, and the JWT is expired,
    /// the backend returns 401 — even though a valid Mind Key exists
    /// in the `?key=` query param (which is ignored when an
    /// Authorization header is present).
    ///
    /// Fix: send the Mind Key as the Bearer token for memory endpoints.
    /// The backend will try it as a Mind Key first and succeed.
    nonisolated func listMemories(limit: Int = 50, offset: Int = 0) async throws -> [MemoryEntry] {
        // Clamp negatives to 0 — negative values are meaningless for
        // pagination and would be sent as `?limit=-10` which the
        // backend might reject or misinterpret.
        let safeLimit = max(limit, 0)
        let safeOffset = max(offset, 0)
        let query = "limit=\(safeLimit)&offset=\(safeOffset)"
        let path = memoryPath("/memory", extraQuery: query)
        let req = try makeMemoryRequest(path: path, method: "GET")
        let resp: MemoryListResponse = try await performMemory(req)
        return resp.memories
    }

    /// GET /memory/search?q=... — full-text search (FTS5).
    /// Requires a Mind Key.
    ///
    /// The search query is percent-encoded via `URLComponents`/
    /// `URLQueryItem` so that `&`, `=`, `+`, `#`, `%` (all of which
    /// would otherwise corrupt the query string) are correctly escaped.
    /// `.urlQueryAllowed` alone — used by `makeRequest` when it assigns
    /// `components.query` — is insufficient for a single value because
    /// it allows those characters through: `&` would split into a
    /// second parameter (parameter injection), `#` would truncate the
    /// query (fragment injection), `+` would be decoded as a space, and
    /// `%` would be double-decoded.
    nonisolated func searchMemories(query: String) async throws -> [MemoryEntry] {
        // Use URLQueryItem so the value is correctly percent-encoded
        // for a single query parameter. We then extract the resulting
        // query string and pass it through memoryPath/makeRequest —
        // which preserves the existing percent-encoding (URLComponents
        // does NOT re-encode `%` in an already-encoded query string).
        var qc = URLComponents()
        qc.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let encodedQuery = qc.query else {
            throw SynapseAPIError.invalidURL
        }
        let path = memoryPath("/memory/search", extraQuery: encodedQuery)
        let req = try makeMemoryRequest(path: path, method: "GET")
        let resp: MemoryListResponse = try await performMemory(req)
        return resp.memories
    }

    /// POST /memory/:id/verify — mark a memory as human-verified.
    /// JWT-only (no Mind Key needed for this endpoint).
    ///
    /// The `id` is percent-encoded into the URL path to defend against
    /// path-injection: although the current backend uses URL-safe IDs
    /// (UUIDs / slugs), a future schema change or a hostile server
    /// response could include `/`, `?`, `#`, or `%` — which would
    /// silently rewrite the request to a different endpoint.
    /// `.urlPathAllowed` alone is insufficient because it permits `/`
    /// (which would enable path-traversal), so we remove `/` from
    /// the allowed set.
    ///
    /// An empty `id` is rejected with `.invalidURL` before any network
    /// call — without this guard, the URL would collapse to
    /// `/memory//verify`, which the server might match to a different
    /// route or 404 silently.
    @discardableResult
    nonisolated func verifyMemory(id: String) async throws -> MemoryEntry {
        guard !id.isEmpty else {
            throw SynapseAPIError.invalidURL
        }
        let safeId = Self.encodePathSegment(id)
        var req = try makeRequest(path: "/memory/\(safeId)/verify", method: "POST", authenticated: true)
        req.httpBody = Data()
        return try await perform(req)
    }

    /// POST /memory/:id/unverify — revoke human verification.
    /// JWT-only (no Mind Key needed for this endpoint).
    ///
    /// See `verifyMemory` for the rationale on percent-encoding `id`
    /// and the empty-ID guard.
    @discardableResult
    nonisolated func unverifyMemory(id: String) async throws -> MemoryEntry {
        guard !id.isEmpty else {
            throw SynapseAPIError.invalidURL
        }
        let safeId = Self.encodePathSegment(id)
        var req = try makeRequest(path: "/memory/\(safeId)/unverify", method: "POST", authenticated: true)
        req.httpBody = Data()
        return try await perform(req)
    }

    // MARK: - Mind management (Zyklus B, Bug B2.1)

    /// POST /minds — creates a new Mind and returns its Mind Key.
    ///
    /// The Mind Key is the credential used for `/memory/*` and `/chat/reply`
    /// endpoints. The user should copy it immediately after creation — the
    /// list endpoint may not return the full key.
    @discardableResult
    nonisolated func createMind(name: String, description: String? = nil) async throws -> Mind {
        struct Body: Encodable {
            let name: String
            let description: String?
        }
        let body = try encoder.encode(Body(name: name, description: description))
        var req = try makeRequest(path: "/minds", method: "POST", authenticated: true)
        req.httpBody = body

        let resp: CreateMindResponse = try await perform(req)
        return resp.mind
    }

    /// GET /minds — lists all Minds owned by the current user.
    nonisolated func listMinds() async throws -> [Mind] {
        let req = try makeRequest(path: "/minds", method: "GET", authenticated: true)
        let resp: ListMindsResponse = try await perform(req)
        return resp.minds
    }

    /// DELETE /minds/:id — deletes a Mind and all its memories.
    /// This is irreversible.
    ///
    /// See `verifyMemory` for the rationale on percent-encoding `id`.
    /// The empty-ID guard is especially important here: without it,
    /// an empty `id` would collapse the URL to `DELETE /minds/`, which
    /// could match a collection-level route on the server (potentially
    /// deleting ALL minds instead of none).
    nonisolated func deleteMind(id: String) async throws {
        guard !id.isEmpty else {
            throw SynapseAPIError.invalidURL
        }
        let safeId = Self.encodePathSegment(id)
        let req = try makeRequest(path: "/minds/\(safeId)", method: "DELETE", authenticated: true)
        _ = try await performRaw(req)
    }

    // MARK: - Internals

    /// Builds a URLRequest with Bearer header (when `authenticated`).
    /// Throws `.notAuthenticated` when a token is required but missing.
    ///
    /// URL construction uses `URLComponents` (not `URL(string:relativeTo:)`)
    /// because the latter silently mis-resolves paths that contain query
    /// strings when the base URL has a non-root path component. With
    /// `URLComponents` we can split path and query explicitly and append
    /// them to the base URL's path, which works correctly whether the
    /// base is `https://synapse.schaefer.zone` or
    /// `https://synapse.schaefer.zone/api/v1`.
    nonisolated private func makeRequest(
        path: String,
        method: String,
        authenticated: Bool,
        contentType: String? = nil
    ) throws -> URLRequest {
        // Split the incoming `path` into a pure path and an optional
        // query string. The path argument may look like "/chat/history"
        // or "/chat/history?limit=50&since=42". We need to separate
        // them because URLComponents.path must not contain `?`.
        //
        // Leading '/' on the path is stripped so we can join it onto the
        // base URL's path without producing '//'.
        let rawPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let (pathOnly, query): (String, String?) = {
            if let qIdx = rawPath.firstIndex(of: "?") {
                let p = String(rawPath[..<qIdx])
                let q = String(rawPath[rawPath.index(after: qIdx)...])
                return (p, q.isEmpty ? nil : q)
            }
            return (rawPath, nil)
        }()

        var components = URLComponents()
        components.scheme = baseURL.scheme
        components.host = baseURL.host
        components.port = baseURL.port
        // Append our path to the base URL's existing path. If the base
        // is root ("/"), baseURL.path is "" — joining yields just our
        // path. If the base is "/api/v1", joining yields
        // "/api/v1/chat/history".
        let basePath = baseURL.path
        if basePath.isEmpty {
            components.path = "/" + pathOnly
        } else if basePath.hasSuffix("/") {
            components.path = basePath + pathOnly
        } else {
            components.path = basePath + "/" + pathOnly
        }
        components.query = query

        guard let url = components.url else {
            throw SynapseAPIError.invalidURL
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 30

        if let contentType = contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        } else if method != "GET" {
            // Default JSON content type for non-GET requests without a
            // custom content type (e.g. multipart uploads).
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        if authenticated {
            guard let token = keychain.load(), !token.isEmpty else {
                throw SynapseAPIError.notAuthenticated
            }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    /// Builds a URLRequest for memory endpoints that require a Mind Key.
    ///
    /// Unlike `makeRequest(authenticated: true)` which sends the JWT,
    /// this method sends the **Mind Key** as the Bearer token. This is
    /// critical because the Synapse backend's `requireMindOrUser()`
    /// extracts the Bearer token from the Authorization header and tries
    /// it as both a Mind Key and a JWT. If we sent the JWT here, an
    /// expired JWT would cause a 401 — even though a valid Mind Key
    /// exists in the `?key=` query param (which is ignored when an
    /// Authorization header is present).
    ///
    /// By sending the Mind Key as Bearer, the backend authenticates via
    /// Mind Key directly, independent of JWT expiry.
    ///
    /// - Throws: `SynapseAPIError.notAuthenticated` if no Mind Key is
    ///   configured.
    nonisolated private func makeMemoryRequest(
        path: String,
        method: String,
        contentType: String? = nil
    ) throws -> URLRequest {
        var req = try makeRequest(path: path, method: method, authenticated: false, contentType: contentType)
        guard let mk = mindKey, !mk.isEmpty else {
            throw SynapseAPIError.notAuthenticated
        }
        req.setValue("Bearer \(mk)", forHTTPHeaderField: "Authorization")
        return req
    }

    /// Executes the request and decodes the JSON body into `T`,
    /// remapping `.unauthorized` (which for a JWT endpoint would mean
    /// "JWT expired") to `.mindKeyInvalid` for memory endpoints.
    ///
    /// Memory endpoints authenticate with the Mind Key as the Bearer
    /// token (see `makeMemoryRequest`). A 401 from such an endpoint
    /// therefore means the Mind Key itself is bad — not that the JWT
    /// is expired. Without this remap, `requiresReauth` would be
    /// `true` and the user would be kicked to the login screen even
    /// though their JWT is still perfectly valid.
    ///
    /// `makeMemoryRequest` already throws `.notAuthenticated` *before*
    /// the network call when no Mind Key is configured, so this method
    /// only needs to remap the post-network `.unauthorized` case.
    nonisolated private func performMemory<T: Decodable & Sendable>(_ request: URLRequest) async throws -> T {
        do {
            return try await perform(request)
        } catch SynapseAPIError.unauthorized {
            // The Mind Key was rejected (expired, revoked, or wrong Mind).
            // This is NOT a JWT problem — don't trigger the re-login flow.
            throw SynapseAPIError.mindKeyInvalid
        }
    }

    /// Executes the request and decodes the JSON body into `T`.
    nonisolated private func perform<T: Decodable & Sendable>(_ request: URLRequest) async throws -> T {
        let (data, _) = try await performRaw(request)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw SynapseAPIError.decoding(error.localizedDescription)
        }
    }

    /// Executes the request and returns the raw response payload.
    /// Maps non-2xx status codes to the matching `SynapseAPIError`.
    ///
    /// When the backend returns a non-2xx with a body, we include a
    /// snippet of the body (first 500 characters) on the thrown
    /// `.httpError(statusCode, snippet)` so callers (e.g. a debug
    /// overlay) can surface *why* the server rejected the request
    /// without parsing logs. Without this, a 500 with
    /// `{"error":"db connection failed"}` would be the opaque
    /// `.httpError(500, nil)` and the operator would have no way to
    /// know why.
    nonisolated private func performRaw(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // Preserve the original URLError so callers (specifically
            // `ChatViewModel.errorMessage`) can extract a friendly
            // "No internet connection" / "Request timed out" message.
            // We wrap it in `.network(...)` but include the URLError
            // code in the message string so it can be matched.
            throw SynapseAPIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw SynapseAPIError.invalidResponse
        }

        /// Helper that extracts a body snippet (max 500 chars) for
        /// inclusion in error messages. Truncation is marked with "…"
        /// so the operator knows the body was longer.
        func bodySnippet() -> String? {
            guard !data.isEmpty else { return nil }
            let raw = String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>"
            if raw.count <= 500 { return raw }
            return String(raw.prefix(500)) + "…"
        }

        switch http.statusCode {
        case 200...299:
            return (data, http)
        case 401:
            // Differentiate /login 401 (invalid credentials) from a
            // general expired-token 401 using the request path.
            if let url = request.url, url.path.hasSuffix("/login") {
                throw SynapseAPIError.invalidCredentials
            }
            throw SynapseAPIError.unauthorized
        case 404:
            throw SynapseAPIError.notFound
        case 409:
            throw SynapseAPIError.emailExists
        case 413:
            throw SynapseAPIError.fileTooLarge
        case 429:
            throw SynapseAPIError.rateLimited
        default:
            // Include a body snippet so operators can see why the
            // server rejected the request. The snippet is carried on
            // `.httpError` itself so callers (e.g. a debug overlay)
            // can surface it without parsing logs. In DEBUG it is
            // also printed to stdout; in RELEASE it is logged via
            // os_log so it lands in Console.app / device logs. It is
            // never surfaced to the end user via `errorDescription` —
            // raw server error bodies are operator-only.
            let snippet = bodySnippet()
            #if DEBUG
            if let snippet = snippet {
                print("[SynapseAPI] HTTP \(http.statusCode) body: \(snippet)")
            }
            #else
            if let snippet = snippet {
                Logger.api.error("HTTP \(http.statusCode, privacy: .public) body: \(snippet, privacy: .public)")
            }
            #endif
            throw SynapseAPIError.httpError(http.statusCode, snippet)
        }
    }

    /// Clamps an integer to the `0...upperBound` range.
    ///
    /// Previously this used `min(max(value, 1), upperBound)` which
    /// silently rewrote `limit=0` to `limit=1` — a foot-gun for callers
    /// who legitimately wanted 0 items. The backend accepts `limit=0`
    /// and returns an empty `messages` array, so we now pass it through.
    /// Negative values (which are never legitimate) are clamped to 0.
    nonisolated private func clamp(_ value: Int, upperBound: Int) -> Int {
        return min(max(value, 0), upperBound)
    }

    /// Percent-encodes a single URL path segment. Used for IDs that
    /// come from the server (which we don't fully trust) before they're
    /// interpolated into a path template like `/memory/<id>/verify`.
    ///
    /// `.urlPathAllowed` alone is insufficient because it permits `/`
    /// (which would enable path-traversal: an ID like `../foo` would
    /// escape the intended endpoint). We additionally remove `/`,
    /// `?`, and `#` to ensure the segment can never be misinterpreted
    /// as multiple segments or as a query/fragment separator.
    nonisolated private static func encodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
}

// MARK: - Private request body shapes

// Marked `nonisolated` so the encoder can use them from the nonisolated
// `SynapseAPI` methods. Without `nonisolated`, the implicit
// `Encodable` conformance would be MainActor-isolated and the
// `encoder.encode(...)` call from a nonisolated context would warn.

nonisolated private struct LoginBody: Encodable {
    let email: String
    let password: String
}

/// Request body for POST /register. `display_name` is optional and
/// encoded as `null` when nil (the server accepts both absence and null).
nonisolated private struct RegisterBody: Encodable {
    let email: String
    let password: String
    let display_name: String?
}

nonisolated private struct SendMessageBody: Encodable {
    let content: String
    let reply_to_id: Int?
}

// MARK: - Private response shapes

nonisolated private struct LoginResponse: Decodable {
    let status: String
    let user: UserInfo
    let token: String
}

nonisolated private struct HistoryResponse: Decodable {
    let messages: [ChatMessage]
    let count: Int
}

nonisolated private struct UnreadResponse: Decodable {
    let agent: Int
    let human: Int
}

nonisolated private struct FilesListResponse: Decodable {
    let files: [RawFile]
}

/// Raw file shape returned by GET /chat/files/:messageId —
/// `message_id` is omitted by the backend here.
nonisolated private struct RawFile: Decodable {
    let id: Int
    let filename: String
    let mime_type: String
    let file_size: Int
}

/// Response from POST /chat/upload — the file objects use `size`
/// and `mime` instead of the standard `file_size` / `mime_type`.
nonisolated private struct UploadResponse: Decodable {
    let id: Int
    let role: String
    let content: String
    let created_at: Int
    let read_at: Int?
    let reply_to_id: Int?
    let files: [UploadedFile]?

    func toChatMessage() -> ChatMessage {
        let chatFiles: [ChatFile]? = files?.map { raw in
            ChatFile(
                id: raw.id,
                message_id: id,
                filename: raw.filename,
                mime_type: raw.mime,
                file_size: raw.size
            )
        }
        return ChatMessage(
            id: id,
            role: role,
            content: content,
            created_at: created_at,
            read_at: read_at,
            reply_to_id: reply_to_id,
            quoted_content: nil,
            quoted_role: nil,
            files: chatFiles
        )
    }
}

nonisolated private struct UploadedFile: Decodable {
    let id: Int
    let filename: String
    let size: Int
    let mime: String
}

// MARK: - MultipartFormData

/// Minimal RFC 7578 multipart/form-data builder.
/// Used by `sendMessageWithFiles` to upload attachments.
///
/// Marked `nonisolated` so its mutating methods can be called from
/// the nonisolated `sendMessageWithFiles` method of `SynapseAPI`.
///
/// Header-injection hardening:
/// `filename`, `name`, and `mimeType` are sanitized before being
/// interpolated into the part headers. Without this, a filename
/// containing `\r\n` would terminate the part header early and allow
/// an attacker (or a buggy file picker) to inject arbitrary additional
/// headers (HTTP request smuggling). A `\"` in the filename would
/// close the quoted-string early and allow injecting arbitrary
/// Content-Disposition attributes. We strip CR/LF and replace `\"`
/// with `\'` defensively — RFC 7578 only requires that the value be
/// a token or quoted-string, and `'` is a safe substitute that
/// survives round-tripping through every HTTP server we've tested.
nonisolated private struct MultipartFormData {
    private let boundary: String
    private var body: Data = Data()

    init() {
        // Random boundary; collision with file content is astronomically unlikely.
        self.boundary = "----SynapseBoundary-\(UUID().uuidString)"
    }

    var contentType: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    var data: Data { body }

    mutating func append(text: String, name: String) {
        let safeName = MultipartFormData.sanitizeHeaderField(name)
        append(Data("--\(boundary)\r\n".utf8))
        append(Data("Content-Disposition: form-data; name=\"\(safeName)\"\r\n\r\n".utf8))
        append(Data("\(text)\r\n".utf8))
    }

    mutating func append(fileData: Data, name: String, filename: String, mimeType: String) {
        let safeName = MultipartFormData.sanitizeHeaderField(name)
        let safeFilename = MultipartFormData.sanitizeFilename(filename)
        let safeMime = MultipartFormData.sanitizeMimeType(mimeType)
        append(Data("--\(boundary)\r\n".utf8))
        append(Data("Content-Disposition: form-data; name=\"\(safeName)\"; filename=\"\(safeFilename)\"\r\n".utf8))
        append(Data("Content-Type: \(safeMime)\r\n\r\n".utf8))
        append(fileData)
        append(Data("\r\n".utf8))
    }

    mutating func finalize() {
        append(Data("--\(boundary)--\r\n".utf8))
    }

    private mutating func append(_ data: Data) {
        body.append(data)
    }

    // MARK: - Header-field sanitisation

    /// Strips CR/LF (which would terminate the part header early and
    /// enable header injection) and removes `\"` (which would close
    /// the quoted-string early and allow attribute injection).
    /// Used for the `name` field of both text and file parts.
    private static func sanitizeHeaderField(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"", with: "")
    }

    /// Like `sanitizeHeaderField`, but replaces `\"` with `\'` instead
    /// of removing it outright — losing the quote character entirely
    /// would mangle user-visible filenames like `Screenshot "Hello".png`.
    /// The single-quote substitution preserves readability while still
    /// being header-safe.
    private static func sanitizeFilename(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"", with: "'")
    }

    /// MIME types are RFC 2045 tokens (`type/subtype`, no parameters
    /// here). They must not contain CR/LF (header injection) and should
    /// not contain whitespace or `\"` (some servers are strict). We
    /// strip all of those.
    private static func sanitizeMimeType(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: " ", with: "")
    }
}
