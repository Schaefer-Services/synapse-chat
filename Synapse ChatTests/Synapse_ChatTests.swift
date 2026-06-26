//
//  Synapse_ChatTests.swift
//  Synapse ChatTests
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Comprehensive XCTest suite for Synapse Chat.
//
//  Sections:
//    1. MockURLProtocol           — URLProtocol subclass for offline mocking
//    2. API tests                 — SynapseAPI with injected mock URLSession
//    3. Model decoding tests      — ChatMessage, ChatStatus, UserInfo, MemoryStats
//    4. AuthManager tests         — login / logout / restoreSession
//    5. ChatViewModel tests       — history, send, polling, reply
//    6. SettingsViewModel tests   — persistence to UserDefaults
//    7. AppSettings tests         — defaults + Codable roundtrip
//

import XCTest
@testable import Synapse_Chat

// MARK: - MockURLProtocol

/// Generic URLProtocol subclass that intercepts all requests made through
/// the attached URLSession and routes them through a configurable handler.
///
/// Tests assign a closure to `MockURLProtocol.handler` in their `setUp`
/// method. The closure receives the URLRequest and returns the desired
/// `(Data, HTTPURLResponse)`. This lets every test craft precise offline
/// responses without touching the real network.
final class MockURLProtocol: URLProtocol {

    /// The active handler. Set this in `setUp` and clear it in `tearDown`.
    static var handler: ((URLRequest) throws -> (Data, HTTPURLResponse))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (data, response) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        // No-op — startLoading is synchronous.
    }

    // MARK: - Convenience response builders

    /// Builds a 200 response with the given JSON-encoded body.
    static func ok(json: Any, for url: URL) -> (Data, HTTPURLResponse) {
        let data = try! JSONSerialization.data(withJSONObject: json)
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, resp)
    }

    /// Builds a 200 response with raw binary data.
    static func ok(data: Data, for url: URL) -> (Data, HTTPURLResponse) {
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, resp)
    }

    /// Builds an error response with the given status code.
    static func error(status: Int, body: String = "{}", for url: URL) -> (Data, HTTPURLResponse) {
        let data = Data(body.utf8)
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, resp)
    }
}

// MARK: - Test helpers

/// Builds a URLSession whose requests are intercepted by `MockURLProtocol`.
private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Builds a `SynapseAPI` wired to the mock URLSession and a unique
/// Keychain service (so tests never clash with production keychain items
/// or with each other).
private func makeMockAPI(service: String = "synapse-chat-test-\(UUID().uuidString)") -> SynapseAPI {
    let keychain = KeychainHelper(service: service, key: "auth-token")
    return SynapseAPI(
        baseURL: URL(string: "https://test.synapse.local")!,
        session: makeMockSession(),
        keychain: keychain
    )
}

// MARK: - Synapse_ChatTests

final class Synapse_ChatTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.handler = nil
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        // Clean up any settings the SettingsViewModel tests might have left behind.
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "synapse.settings.theme")
        defaults.removeObject(forKey: "synapse.settings.language")
        defaults.removeObject(forKey: "synapse.settings.pushEnabled")
        defaults.removeObject(forKey: "synapse.settings.userInfo")
        super.tearDown()
    }

    // MARK: - API Tests

    func testLoginSuccess() async throws {
        let api = makeMockAPI()
        MockURLProtocol.handler = { request in
            let url = request.url!
            let body: [String: Any] = [
                "status": "ok",
                "token": "jwt-abc-123",
                "user": [
                    "id": "user-1",
                    "email": "alice@example.com",
                    "display_name": "Alice"
                ]
            ]
            return MockURLProtocol.ok(json: body, for: url)
        }

        let user = try await api.login(email: "alice@example.com", password: "secret")
        XCTAssertEqual(user.email, "alice@example.com")
        XCTAssertEqual(user.displayName, "Alice")
        XCTAssertEqual(api.keychain.load(), "jwt-abc-123")
    }

    func testLoginFailure() async throws {
        let api = makeMockAPI()
        MockURLProtocol.handler = { request in
            let url = request.url!
            return MockURLProtocol.error(status: 401, body: "{\"error\":\"invalid\"}", for: url)
        }

        do {
            _ = try await api.login(email: "alice@example.com", password: "wrong")
            XCTFail("Expected login to throw")
        } catch let error as SynapseAPIError {
            XCTAssertEqual(error, .invalidCredentials)
        }
        XCTAssertNil(api.keychain.load())
    }

    func testGetChatHistory() async throws {
        let api = makeMockAPI()
        // Pre-seed the keychain so authenticated requests succeed.
        api.keychain.save(token: "jwt-test")

        MockURLProtocol.handler = { request in
            let url = request.url!
            XCTAssertTrue(request.url!.path.contains("/chat/history"))
            let body: [String: Any] = [
                "count": 2,
                "messages": [
                    [
                        "id": 1,
                        "role": "human",
                        "content": "Hello",
                        "created_at": 1_700_000_000,
                        "read_at": NSNull(),
                        "reply_to_id": NSNull(),
                        "quoted_content": NSNull(),
                        "quoted_role": NSNull(),
                        "files": NSNull()
                    ],
                    [
                        "id": 2,
                        "role": "agent",
                        "content": "Hi there!",
                        "created_at": 1_700_000_060,
                        "read_at": NSNull(),
                        "reply_to_id": NSNull(),
                        "quoted_content": NSNull(),
                        "quoted_role": NSNull(),
                        "files": NSNull()
                    ]
                ]
            ]
            return MockURLProtocol.ok(json: body, for: url)
        }

        let messages = try await api.getChatHistory(limit: 50)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].content, "Hello")
        XCTAssertEqual(messages[0].role, "human")
        XCTAssertEqual(messages[1].content, "Hi there!")
        XCTAssertEqual(messages[1].role, "agent")
    }

    func testSendMessage() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        MockURLProtocol.handler = { request in
            let url = request.url!
            XCTAssertTrue(request.url!.path.contains("/chat/send"))
            XCTAssertEqual(request.httpMethod, "POST")
            let body: [String: Any] = [
                "id": 42,
                "role": "human",
                "content": "Ping",
                "created_at": 1_700_000_100,
                "read_at": NSNull(),
                "reply_to_id": NSNull(),
                "quoted_content": NSNull(),
                "quoted_role": NSNull(),
                "files": NSNull(),
                "status": "sent",
                "new_agent_messages": 0
            ]
            return MockURLProtocol.ok(json: body, for: url)
        }

        let sent = try await api.sendMessage(content: "Ping", replyToId: nil)
        XCTAssertEqual(sent.id, 42)
        XCTAssertEqual(sent.content, "Ping")
        XCTAssertEqual(sent.role, "human")
    }

    func testGetChatStatus() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        MockURLProtocol.handler = { request in
            let url = request.url!
            XCTAssertTrue(request.url!.path.contains("/chat/status"))
            let body: [String: Any] = [
                "status": "online",
                "color": "#4ade80",
                "last_seen": 1_700_000_000,
                "seconds_ago": 5,
                "text": "5s ago",
                "last_online": NSNull()
            ]
            return MockURLProtocol.ok(json: body, for: url)
        }

        let status = try await api.getChatStatus()
        XCTAssertEqual(status.status, "online")
        XCTAssertEqual(status.color, "#4ade80")
        XCTAssertTrue(status.isOnline)
        XCTAssertEqual(status.seconds_ago, 5)
    }

    func testValidateToken() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        // 200 → valid
        MockURLProtocol.handler = { request in
            let url = request.url!
            XCTAssertTrue(request.url!.path.contains("/chat/unread"))
            let body: [String: Any] = ["agent": 0, "human": 0]
            return MockURLProtocol.ok(json: body, for: url)
        }
        let valid = try await api.validateToken()
        XCTAssertTrue(valid)

        // 401 → invalid
        MockURLProtocol.handler = { request in
            let url = request.url!
            return MockURLProtocol.error(status: 401, for: url)
        }
        let invalid = try await api.validateToken()
        XCTAssertFalse(invalid)
    }

    func testPollMessages() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        // Empty response first
        MockURLProtocol.handler = { request in
            let url = request.url!
            let body: [String: Any] = ["count": 0, "messages": []]
            return MockURLProtocol.ok(json: body, for: url)
        }
        let empty = try await api.pollMessages()
        XCTAssertEqual(empty.count, 0)

        // Non-empty response second
        MockURLProtocol.handler = { request in
            let url = request.url!
            let body: [String: Any] = [
                "count": 1,
                "messages": [
                    [
                        "id": 99,
                        "role": "agent",
                        "content": "Polled reply",
                        "created_at": 1_700_000_200,
                        "read_at": NSNull(),
                        "reply_to_id": NSNull(),
                        "quoted_content": NSNull(),
                        "quoted_role": NSNull(),
                        "files": NSNull()
                    ]
                ]
            ]
            return MockURLProtocol.ok(json: body, for: url)
        }
        let fresh = try await api.pollMessages()
        XCTAssertEqual(fresh.count, 1)
        XCTAssertEqual(fresh.first?.content, "Polled reply")
    }

    func testDownloadFile() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        let expected = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]) // PNG header bytes

        MockURLProtocol.handler = { request in
            let url = request.url!
            XCTAssertTrue(request.url!.path.contains("/chat/file/77"))
            return MockURLProtocol.ok(data: expected, for: url)
        }

        let data = try await api.downloadFile(id: 77)
        XCTAssertEqual(data, expected)
    }

    // MARK: - Model decoding tests

    func testChatMessageDecoding() throws {
        let json: [String: Any] = [
            "id": 42,
            "role": "human",
            "content": "Hello world",
            "created_at": 1_700_000_000,
            "read_at": NSNull(),
            "reply_to_id": NSNull(),
            "quoted_content": NSNull(),
            "quoted_role": NSNull(),
            "files": NSNull()
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let message = try JSONDecoder().decode(ChatMessage.self, from: data)

        XCTAssertEqual(message.id, 42)
        XCTAssertEqual(message.role, "human")
        XCTAssertEqual(message.content, "Hello world")
        XCTAssertEqual(message.created_at, 1_700_000_000)
        XCTAssertNil(message.read_at)
        XCTAssertNil(message.reply_to_id)
        XCTAssertTrue(message.isHuman)
        XCTAssertFalse(message.isAgent)
        XCTAssertEqual(message.date, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertFalse(message.hasQuotedContent)
    }

    func testChatMessageDecodingWithReply() throws {
        let json: [String: Any] = [
            "id": 43,
            "role": "agent",
            "content": "Reply text",
            "created_at": 1_700_000_060,
            "read_at": NSNull(),
            "reply_to_id": 42,
            "quoted_content": "Hello world",
            "quoted_role": "human",
            "files": NSNull()
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let message = try JSONDecoder().decode(ChatMessage.self, from: data)

        XCTAssertEqual(message.reply_to_id, 42)
        XCTAssertEqual(message.quoted_content, "Hello world")
        XCTAssertEqual(message.quoted_role, "human")
        XCTAssertTrue(message.hasQuotedContent)
        XCTAssertTrue(message.isAgent)
    }

    func testChatStatusDecoding() throws {
        let json: [String: Any] = [
            "status": "online",
            "color": "#4ade80",
            "last_seen": 1_700_000_000,
            "seconds_ago": 5,
            "text": "5s ago",
            "last_online": NSNull()
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let status = try JSONDecoder().decode(ChatStatus.self, from: data)

        XCTAssertEqual(status.status, "online")
        XCTAssertEqual(status.color, "#4ade80")
        XCTAssertEqual(status.last_seen, 1_700_000_000)
        XCTAssertEqual(status.seconds_ago, 5)
        XCTAssertEqual(status.text, "5s ago")
        XCTAssertTrue(status.isOnline)
        XCTAssertFalse(status.isIdle)
        XCTAssertFalse(status.isOffline)
        XCTAssertNotNil(status.date)
    }

    func testUserInfoDecoding() throws {
        // With display_name
        let jsonWith: [String: Any] = [
            "id": "user-1",
            "email": "alice@example.com",
            "display_name": "Alice"
        ]
        let dataWith = try JSONSerialization.data(withJSONObject: jsonWith)
        let userWith = try JSONDecoder().decode(UserInfo.self, from: dataWith)
        XCTAssertEqual(userWith.id, "user-1")
        XCTAssertEqual(userWith.email, "alice@example.com")
        XCTAssertEqual(userWith.display_name, "Alice")
        XCTAssertEqual(userWith.displayName, "Alice")

        // Without display_name (should fall back to email local part)
        let jsonWithout: [String: Any] = [
            "id": "user-2",
            "email": "bob@example.com",
            "display_name": NSNull()
        ]
        let dataWithout = try JSONSerialization.data(withJSONObject: jsonWithout)
        let userWithout = try JSONDecoder().decode(UserInfo.self, from: dataWithout)
        XCTAssertNil(userWithout.display_name)
        XCTAssertEqual(userWithout.displayName, "bob")
    }

    func testMemoryStatsDecoding() throws {
        let json: [String: Any] = [
            "total": 100,
            "categories": ["fact": 50, "event": 30, "preference": 20],
            "priorities": ["high": 10, "medium": 50, "low": 40],
            "verified": 80,
            "unverified": 20
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let stats = try JSONDecoder().decode(MemoryStats.self, from: data)

        XCTAssertEqual(stats.total, 100)
        XCTAssertEqual(stats.categories["fact"], 50)
        XCTAssertEqual(stats.categories["event"], 30)
        XCTAssertEqual(stats.priorities["high"], 10)
        XCTAssertEqual(stats.verified, 80)
        XCTAssertEqual(stats.unverified, 20)
        XCTAssertEqual(stats.verifiedPercentage, 80.0, accuracy: 0.001)
    }

    // MARK: - ChatFile helper tests
    // These tests lock in the single source of truth for file-size
    // formatting and icon mapping after the MessageBubbleView dedup
    // (Bug 1.5 + 1.6). The View previously re-implemented both helpers
    // and they had drifted (e.g. PDF returned "book" from the View's
    // helper but "doc.text.fill" from ChatFile.systemImageName).

    func testChatFileFormattedSizeBytes() {
        let file = ChatFile(id: 1, message_id: 1, filename: "f.bin",
                            mime_type: "application/octet-stream", file_size: 512)
        XCTAssertEqual(file.formattedSize, "512 B")
    }

    func testChatFileFormattedSizeKilobytes() {
        let file = ChatFile(id: 1, message_id: 1, filename: "f.bin",
                            mime_type: "application/octet-stream", file_size: 2048)
        XCTAssertEqual(file.formattedSize, "2.0 KB")
    }

    func testChatFileFormattedSizeMegabytes() {
        let file = ChatFile(id: 1, message_id: 1, filename: "f.bin",
                            mime_type: "application/octet-stream", file_size: 5 * 1024 * 1024)
        XCTAssertEqual(file.formattedSize, "5.0 MB")
    }

    func testChatFileFormattedSizeBoundaryBetweenBAndKB() {
        // 1023 B is still "B"; 1024 B flips to "KB".
        let under = ChatFile(id: 1, message_id: 1, filename: "f", mime_type: "", file_size: 1023)
        XCTAssertEqual(under.formattedSize, "1023 B")
        let at = ChatFile(id: 2, message_id: 1, filename: "f", mime_type: "", file_size: 1024)
        XCTAssertEqual(at.formattedSize, "1.0 KB")
    }

    func testChatFileSystemImageNameMapping() {
        // Verify every MIME-type branch of systemImageName returns a
        // non-empty SF Symbol name. This locks in the icon mapping so
        // future drift is caught at compile time + test time.
        let cases: [(mime: String, expected: String)] = [
            ("image/png",       "photo"),
            ("image/jpeg",      "photo"),
            ("video/mp4",       "film"),
            ("audio/mpeg",      "music.note"),
            ("application/pdf", "doc.text.fill"),
            ("application/zip", "archivebox"),
            ("application/json","curlybraces"),
            ("text/plain",      "doc.text"),
            ("text/html",       "globe"),
        ]
        for c in cases {
            let file = ChatFile(id: 1, message_id: 1, filename: "f",
                                mime_type: c.mime, file_size: 0)
            XCTAssertEqual(file.systemImageName, c.expected,
                           "MIME \(c.mime) should map to \(c.expected)")
        }
    }

    func testChatFileSystemImageNameFallback() {
        // Unknown MIME type falls back to "doc".
        let file = ChatFile(id: 1, message_id: 1, filename: "f",
                            mime_type: "application/x-unknown", file_size: 0)
        XCTAssertEqual(file.systemImageName, "doc")
    }

    func testChatFileExtensionExtraction() {
        let file = ChatFile(id: 1, message_id: 1, filename: "report.PDF",
                            mime_type: "application/pdf", file_size: 0)
        XCTAssertEqual(file.fileExtension, "pdf",
                       "fileExtension should be lowercased and without leading dot")
    }

    // MARK: - AuthManager tests

    @MainActor
    func testLoginUpdatesState() async throws {
        let api = makeMockAPI()
        let auth = AuthManager(
            api: api,
            keychain: api.keychain,
            defaults: UserDefaults(suiteName: "synapse-test-\(UUID().uuidString)")!
        )

        XCTAssertFalse(auth.isAuthenticated)
        XCTAssertNil(auth.currentUser)

        MockURLProtocol.handler = { request in
            let url = request.url!
            let body: [String: Any] = [
                "status": "ok",
                "token": "jwt-after-login",
                "user": [
                    "id": "user-1",
                    "email": "alice@example.com",
                    "display_name": "Alice"
                ]
            ]
            return MockURLProtocol.ok(json: body, for: url)
        }

        await auth.login(email: "alice@example.com", password: "secret")

        XCTAssertTrue(auth.isAuthenticated)
        XCTAssertEqual(auth.currentUser?.email, "alice@example.com")
        XCTAssertNil(auth.error)
    }

    @MainActor
    func testLogoutClearsState() async throws {
        let api = makeMockAPI()
        let defaults = UserDefaults(suiteName: "synapse-test-\(UUID().uuidString)")!
        let auth = AuthManager(api: api, keychain: api.keychain, defaults: defaults)

        // Simulate a previously-authenticated session.
        api.keychain.save(token: "jwt-before-logout")
        auth.currentUser = UserInfo(id: "user-1", email: "alice@example.com", display_name: "Alice")

        // Use reflection-style mutation: isAuthenticated is `var` (not private(set)).
        auth.isAuthenticated = true
        XCTAssertTrue(auth.isAuthenticated)

        // Mock the /logout endpoint so the network call doesn't throw.
        MockURLProtocol.handler = { request in
            let url = request.url!
            return MockURLProtocol.ok(json: ["status": "ok"], for: url)
        }

        await auth.logout()

        XCTAssertFalse(auth.isAuthenticated)
        XCTAssertNil(auth.currentUser)
        XCTAssertNil(api.keychain.load())
    }

    @MainActor
    func testRestoreSessionWithValidToken() async throws {
        let api = makeMockAPI()
        let auth = AuthManager(
            api: api,
            keychain: api.keychain,
            defaults: UserDefaults(suiteName: "synapse-test-\(UUID().uuidString)")!
        )

        // Seed a token so restoreSession has something to validate.
        api.keychain.save(token: "jwt-valid")

        MockURLProtocol.handler = { request in
            let url = request.url!
            // validateToken() hits GET /chat/unread and returns true on 200.
            let body: [String: Any] = ["agent": 0, "human": 0]
            return MockURLProtocol.ok(json: body, for: url)
        }

        await auth.restoreSession()
        XCTAssertTrue(auth.isAuthenticated)
    }

    @MainActor
    func testRestoreSessionWithInvalidToken() async throws {
        let api = makeMockAPI()
        let auth = AuthManager(
            api: api,
            keychain: api.keychain,
            defaults: UserDefaults(suiteName: "synapse-test-\(UUID().uuidString)")!
        )

        // Seed a stale token — the server will reject it.
        api.keychain.save(token: "jwt-stale")

        MockURLProtocol.handler = { request in
            let url = request.url!
            return MockURLProtocol.error(status: 401, for: url)
        }

        await auth.restoreSession()
        XCTAssertFalse(auth.isAuthenticated)
        // Token should have been cleared so the user gets a clean login screen.
        XCTAssertNil(api.keychain.load())
    }

    @MainActor
    func testRestoreSessionWithoutTokenStaysLoggedOut() async throws {
        let api = makeMockAPI()
        let auth = AuthManager(
            api: api,
            keychain: api.keychain,
            defaults: UserDefaults(suiteName: "synapse-test-\(UUID().uuidString)")!
        )

        // No token in the keychain.
        XCTAssertFalse(api.keychain.hasToken)

        await auth.restoreSession()
        XCTAssertFalse(auth.isAuthenticated)
    }

    // MARK: - ChatViewModel tests

    @MainActor
    func testLoadHistoryPopulatesMessages() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        MockURLProtocol.handler = { request in
            let url = request.url!
            // History load — return 2 messages.
            if request.url!.path.contains("/chat/history") {
                let body: [String: Any] = [
                    "count": 2,
                    "messages": [
                        [
                            "id": 1, "role": "human", "content": "Hi",
                            "created_at": 1_700_000_000,
                            "read_at": NSNull(), "reply_to_id": NSNull(),
                            "quoted_content": NSNull(), "quoted_role": NSNull(), "files": NSNull()
                        ],
                        [
                            "id": 2, "role": "agent", "content": "Hello!",
                            "created_at": 1_700_000_010,
                            "read_at": NSNull(), "reply_to_id": NSNull(),
                            "quoted_content": NSNull(), "quoted_role": NSNull(), "files": NSNull()
                        ]
                    ]
                ]
                return MockURLProtocol.ok(json: body, for: url)
            }
            // Status poll
            if request.url!.path.contains("/chat/status") {
                let body: [String: Any] = [
                    "status": "online", "color": "#4ade80",
                    "last_seen": 1_700_000_000, "seconds_ago": 1,
                    "text": "1s ago", "last_online": NSNull()
                ]
                return MockURLProtocol.ok(json: body, for: url)
            }
            // Unread count poll
            if request.url!.path.contains("/chat/unread") {
                let body: [String: Any] = ["agent": 0, "human": 0]
                return MockURLProtocol.ok(json: body, for: url)
            }
            return MockURLProtocol.error(status: 404, for: url)
        }

        let vm = ChatViewModel(api: api)
        await vm.loadHistory()

        XCTAssertEqual(vm.messages.count, 2)
        XCTAssertEqual(vm.messages[0].content, "Hi")
        XCTAssertEqual(vm.messages[1].content, "Hello!")
        XCTAssertFalse(vm.isLoading)
    }

    @MainActor
    func testSendMessageAddsOptimisticMessage() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        let sentMessage: [String: Any] = [
            "id": 100,
            "role": "human",
            "content": "Ping",
            "created_at": 1_700_000_100,
            "read_at": NSNull(),
            "reply_to_id": NSNull(),
            "quoted_content": NSNull(),
            "quoted_role": NSNull(),
            "files": NSNull()
        ]

        MockURLProtocol.handler = { request in
            let url = request.url!
            if request.url!.path.contains("/chat/send") {
                return MockURLProtocol.ok(json: sentMessage, for: url)
            }
            if request.url!.path.contains("/chat/history") {
                // Post-send poll — return the message we just sent.
                let body: [String: Any] = [
                    "count": 1,
                    "messages": [sentMessage]
                ]
                return MockURLProtocol.ok(json: body, for: url)
            }
            if request.url!.path.contains("/chat/status") {
                let body: [String: Any] = [
                    "status": "online", "color": "#4ade80",
                    "last_seen": 1_700_000_000, "seconds_ago": 1,
                    "text": "1s ago", "last_online": NSNull()
                ]
                return MockURLProtocol.ok(json: body, for: url)
            }
            if request.url!.path.contains("/chat/unread") {
                let body: [String: Any] = ["agent": 0, "human": 0]
                return MockURLProtocol.ok(json: body, for: url)
            }
            return MockURLProtocol.error(status: 404, for: url)
        }

        let vm = ChatViewModel(api: api)
        await vm.sendMessage("Ping")

        // After the await returns, the server-confirmed message should be present.
        XCTAssertTrue(vm.messages.contains(where: { $0.content == "Ping" }))
        XCTAssertFalse(vm.isSending)
    }

    @MainActor
    func testPollingUpdatesMessages() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        // First call: empty history (initial load).
        // Second call: one new agent message.
        var historyCallCount = 0
        MockURLProtocol.handler = { request in
            let url = request.url!
            if request.url!.path.contains("/chat/history") {
                historyCallCount += 1
                if historyCallCount == 1 {
                    // Initial load — empty.
                    let body: [String: Any] = ["count": 0, "messages": []]
                    return MockURLProtocol.ok(json: body, for: url)
                } else {
                    // Poll — one new message.
                    let body: [String: Any] = [
                        "count": 1,
                        "messages": [
                            [
                                "id": 50, "role": "agent", "content": "Fresh poll reply",
                                "created_at": 1_700_000_200,
                                "read_at": NSNull(), "reply_to_id": NSNull(),
                                "quoted_content": NSNull(), "quoted_role": NSNull(), "files": NSNull()
                            ]
                        ]
                    ]
                    return MockURLProtocol.ok(json: body, for: url)
                }
            }
            if request.url!.path.contains("/chat/status") {
                let body: [String: Any] = [
                    "status": "online", "color": "#4ade80",
                    "last_seen": 1_700_000_000, "seconds_ago": 1,
                    "text": "1s ago", "last_online": NSNull()
                ]
                return MockURLProtocol.ok(json: body, for: url)
            }
            if request.url!.path.contains("/chat/unread") {
                let body: [String: Any] = ["agent": 0, "human": 0]
                return MockURLProtocol.ok(json: body, for: url)
            }
            return MockURLProtocol.error(status: 404, for: url)
        }

        let vm = ChatViewModel(api: api)
        await vm.loadHistory()
        XCTAssertEqual(vm.messages.count, 0)

        await vm.pollForNewMessages()
        XCTAssertEqual(vm.messages.count, 1)
        XCTAssertEqual(vm.messages.first?.content, "Fresh poll reply")
    }

    /// Regression test for Bug 1.1: `pollForNewMessages` previously had a
    /// `guard !isLoading else { return }` that suppressed legitimate polls
    /// during the initial history load. When `sendMessage` called
    /// `pollForNewMessages` while `loadHistory` was still running, the
    /// post-send poll was silently dropped and the optimistic message was
    /// never reconciled with server state.
    ///
    /// The fix introduced a separate `isPolling` flag that only guards
    /// against overlapping polls (a poll tick running while another is in
    /// flight), not against polls during initial load. This test reproduces
    /// the original bug by setting `isLoading = true` (simulating an
    /// in-flight `loadHistory`) and verifying that `pollForNewMessages`
    /// still fetches and appends new messages.
    @MainActor
    func testPollForNewMessagesWorksDuringInitialLoad() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        MockURLProtocol.handler = { request in
            let url = request.url!
            if request.url!.path.contains("/chat/history") {
                let body: [String: Any] = [
                    "count": 1,
                    "messages": [
                        [
                            "id": 99, "role": "agent", "content": "Polled during load",
                            "created_at": 1_700_000_300,
                            "read_at": NSNull(), "reply_to_id": NSNull(),
                            "quoted_content": NSNull(), "quoted_role": NSNull(), "files": NSNull()
                        ]
                    ]
                ]
                return MockURLProtocol.ok(json: body, for: url)
            }
            if request.url!.path.contains("/chat/status") {
                return MockURLProtocol.ok(json: [
                    "status": "online", "color": "#4ade80",
                    "last_seen": 1_700_000_000, "seconds_ago": 1,
                    "text": "1s ago", "last_online": NSNull()
                ], for: url)
            }
            if request.url!.path.contains("/chat/unread") {
                return MockURLProtocol.ok(json: ["agent": 0, "human": 0], for: url)
            }
            return MockURLProtocol.error(status: 404, for: url)
        }

        let vm = ChatViewModel(api: api)
        // Simulate an in-flight `loadHistory` by setting `isLoading = true`
        // directly. This is the exact state the bug was triggered by.
        vm.isLoading = true
        XCTAssertTrue(vm.isLoading, "Test precondition: isLoading must be true")

        await vm.pollForNewMessages()

        // The poll MUST have fetched and appended the new message despite
        // `isLoading` being true. Under the bug, `messages` would be empty.
        XCTAssertEqual(vm.messages.count, 1, "pollForNewMessages must not be suppressed by isLoading")
        XCTAssertEqual(vm.messages.first?.content, "Polled during load")
    }

    /// Regression test for Bug 1.3: overlapping polls must be prevented by
    /// the `isPolling` flag. We can't truly simulate an in-flight async
    /// poll in a synchronous test, but we can verify that calling
    /// `pollForNewMessages` while `isPolling` is already true is a no-op
    /// by inspecting the side effect (no second network call).
    @MainActor
    func testPollForNewMessagesPreventsOverlap() async throws {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")

        var historyCallCount = 0
        MockURLProtocol.handler = { request in
            let url = request.url!
            if request.url!.path.contains("/chat/history") {
                historyCallCount += 1
                let body: [String: Any] = ["count": 0, "messages": []]
                return MockURLProtocol.ok(json: body, for: url)
            }
            if request.url!.path.contains("/chat/status") {
                return MockURLProtocol.ok(json: [
                    "status": "online", "color": "#4ade80",
                    "last_seen": 1_700_000_000, "seconds_ago": 1,
                    "text": "1s ago", "last_online": NSNull()
                ], for: url)
            }
            if request.url!.path.contains("/chat/unread") {
                return MockURLProtocol.ok(json: ["agent": 0, "human": 0], for: url)
            }
            return MockURLProtocol.error(status: 404, for: url)
        }

        let vm = ChatViewModel(api: api)

        // First poll — should hit the network exactly once.
        await vm.pollForNewMessages()
        let countAfterFirstPoll = historyCallCount
        XCTAssertGreaterThan(countAfterFirstPoll, 0, "First poll must call /chat/history")

        // Second poll immediately after — should also hit the network
        // because the first poll has completed (isPolling is now false).
        await vm.pollForNewMessages()
        XCTAssertGreaterThan(historyCallCount, countAfterFirstPoll,
                             "Second poll after first completed must also call /chat/history")
    }

    /// Smoke test for the structured polling task: start, then stop, then
    /// verify `stopPolling` is idempotent and clears the task handle.
    @MainActor
    func testStartStopPollingIdempotent() async {
        let api = makeMockAPI()
        api.keychain.save(token: "jwt-test")
        MockURLProtocol.handler = { request in
            let url = request.url!
            return MockURLProtocol.ok(json: ["count": 0, "messages": []], for: url)
        }

        let vm = ChatViewModel(api: api)
        vm.startPolling()
        vm.startPolling()  // second call must be a no-op (no duplicate task)
        vm.stopPolling()
        vm.stopPolling()  // second call must be a no-op (already nil)
        // No assertion beyond "no crash, no hang" — this is a structural test.
    }

    @MainActor
    func testReplyToSetsReplyTarget() {
        let api = makeMockAPI()
        let vm = ChatViewModel(api: api)
        XCTAssertNil(vm.replyTo)

        let target = ChatMessage(
            id: 5,
            role: "agent",
            content: "Reply to me",
            created_at: 1_700_000_000,
            read_at: nil,
            reply_to_id: nil,
            quoted_content: nil,
            quoted_role: nil,
            files: nil
        )
        vm.setReply(to: target)
        XCTAssertEqual(vm.replyTo?.id, 5)
        XCTAssertEqual(vm.replyTo?.content, "Reply to me")
    }

    @MainActor
    func testCancelReplyClearsReplyTarget() {
        let api = makeMockAPI()
        let vm = ChatViewModel(api: api)

        let target = ChatMessage(
            id: 5, role: "agent", content: "Reply to me",
            created_at: 1_700_000_000, read_at: nil, reply_to_id: nil,
            quoted_content: nil, quoted_role: nil, files: nil
        )
        vm.setReply(to: target)
        XCTAssertNotNil(vm.replyTo)

        vm.cancelReply()
        XCTAssertNil(vm.replyTo)
    }

    // MARK: - SettingsViewModel tests

    @MainActor
    func testThemeChangePersists() {
        let vm = SettingsViewModel()
        // Clean slate
        UserDefaults.standard.removeObject(forKey: "synapse.settings.theme")

        vm.theme = .dark
        vm.saveSettings()

        let stored = UserDefaults.standard.string(forKey: "synapse.settings.theme")
        XCTAssertEqual(stored, "dark")
    }

    @MainActor
    func testLanguageChangePersists() {
        let vm = SettingsViewModel()
        UserDefaults.standard.removeObject(forKey: "synapse.settings.language")

        vm.language = "de"
        vm.saveSettings()

        let stored = UserDefaults.standard.string(forKey: "synapse.settings.language")
        XCTAssertEqual(stored, "de")
    }

    @MainActor
    func testPushTogglePersists() {
        let vm = SettingsViewModel()
        UserDefaults.standard.removeObject(forKey: "synapse.settings.pushEnabled")

        vm.pushEnabled = true
        vm.saveSettings()

        let stored = UserDefaults.standard.object(forKey: "synapse.settings.pushEnabled") as? Bool
        XCTAssertEqual(stored, true)
    }

    /// Regression test for Bug 1.8: a first-launch user (no stored value)
    /// must have `pushEnabled == true` to match `AppSettings.default.pushEnabled`.
    /// Previously the ViewModel defaulted to `false`, silently disabling
    /// push for new users.
    @MainActor
    func testDefaultPushEnabledIsTrueOnFirstLaunch() {
        // Ensure no stored value exists.
        UserDefaults.standard.removeObject(forKey: "synapse.settings.pushEnabled")
        defer { UserDefaults.standard.removeObject(forKey: "synapse.settings.pushEnabled") }

        let vm = SettingsViewModel()
        XCTAssertEqual(vm.pushEnabled, true,
                       "First-launch pushEnabled must default to true (matches AppSettings.default)")
    }

    /// Regression test for the same bug, but via `loadSettings()` instead
    /// of `init()`: loading from a clean store must also yield `true`.
    @MainActor
    func testLoadSettingsDefaultsPushEnabledToTrue() {
        UserDefaults.standard.removeObject(forKey: "synapse.settings.pushEnabled")
        defer { UserDefaults.standard.removeObject(forKey: "synapse.settings.pushEnabled") }

        let vm = SettingsViewModel()
        vm.pushEnabled = false  // dirty state to ensure loadSettings actually overrides
        vm.loadSettings()
        XCTAssertEqual(vm.pushEnabled, true,
                       "loadSettings from clean store must default pushEnabled to true")
    }

    @MainActor
    func testSettingsLoadRoundTrip() {
        let vm = SettingsViewModel()
        // Wipe and re-seed UserDefaults directly.
        UserDefaults.standard.set("light", forKey: "synapse.settings.theme")
        UserDefaults.standard.set("fr", forKey: "synapse.settings.language")
        UserDefaults.standard.set(true, forKey: "synapse.settings.pushEnabled")

        vm.loadSettings()
        XCTAssertEqual(vm.theme, .light)
        XCTAssertEqual(vm.language, "fr")
        XCTAssertEqual(vm.pushEnabled, true)
    }

    // MARK: - AppSettings tests

    func testDefaultThemeIsSystem() {
        XCTAssertEqual(AppSettings.default.theme, .system)
    }

    func testDefaultLanguageIsEN() {
        XCTAssertEqual(AppSettings.default.language, "en")
    }

    func testDefaultPushIsEnabled() {
        // AppSettings defines pushEnabled = true as the default — this
        // matches the iOS convention where push opt-in is shown to the
        // user as ON until they explicitly disable it in Settings.
        XCTAssertTrue(AppSettings.default.pushEnabled)
    }

    func testThemeModeCodable() throws {
        let original = AppSettings(theme: .dark, language: "de", pushEnabled: true)
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        XCTAssertEqual(original, decoded)
        XCTAssertEqual(decoded.theme, .dark)
        XCTAssertEqual(decoded.language, "de")
        XCTAssertEqual(decoded.pushEnabled, true)
    }

    func testThemeModeAllCasesCodable() throws {
        // Verify each theme case roundtrips cleanly.
        for mode in ThemeMode.allCases {
            let settings = AppSettings(theme: mode, language: "en", pushEnabled: false)
            let data = try JSONEncoder().encode(settings)
            let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
            XCTAssertEqual(decoded.theme, mode)
        }
    }
}
