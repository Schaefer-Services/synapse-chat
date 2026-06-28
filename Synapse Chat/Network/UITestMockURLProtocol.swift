//
//  UITestMockURLProtocol.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 25.06.26.
//
//  URLProtocol subclass used ONLY when the app is launched with the
//  `-UITestMockMode` launch argument from a UI test. It intercepts all
//  HTTP requests and returns canned, offline-friendly responses so that
//  UI tests can run without a real backend.
//
//  This file is compiled into the app target (not the test target)
//  because URLProtocol registration happens inside the app process.
//

import Foundation

#if DEBUG
final class UITestMockURLProtocol: URLProtocol {

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (data, response) = Self.cannedResponse(for: request, url: url)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() { }

    // MARK: - Canned responses

    /// Returns a deterministic mock response based on the request URL path.
    private static func cannedResponse(for request: URLRequest, url: URL) -> (Data, HTTPURLResponse) {
        let path = url.path
        let method = request.httpMethod ?? "GET"

        // POST /login — succeeds unless `-UITestLoginFails` was passed.
        if path.hasSuffix("/login") && method == "POST" {
            if ProcessInfo.processInfo.arguments.contains("-UITestLoginFails") {
                return error(status: 401, body: "{\"error\":\"invalid credentials\"}", url: url)
            }
            return json([
                "status": "ok",
                "token": "ui-test-jwt-token",
                "user": [
                    "id": "ui-test-user",
                    "email": "uitest@example.com",
                    "display_name": "UI Test User"
                ]
            ], url: url)
        }

        // POST /register — succeeds unless `-UITestRegisterFails` was
        // passed (returns 409 to simulate "email already exists").
        // Returns the same shape as /login so AuthManager.register()
        // can decode it directly into a logged-in session.
        if path.hasSuffix("/register") && method == "POST" {
            if ProcessInfo.processInfo.arguments.contains("-UITestRegisterFails") {
                return error(status: 409, body: "{\"error\":\"exists\"}", url: url)
            }
            // Echo the email from the request body so the UI test can
            // verify the registered user's email appears in the chat
            // header / settings.
            var email = "uitest@example.com"
            var displayName: String? = "UI Test User"
            if let body = request.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                if let e = json["email"] as? String { email = e }
                // `display_name` may be null when the user skips it.
                if let dn = json["display_name"] as? String { displayName = dn }
                else { displayName = nil }
            }
            var user: [String: Any] = [
                "id": "ui-test-user",
                "email": email
            ]
            if let displayName = displayName {
                user["display_name"] = displayName
            }
            return json([
                "status": "registered",
                "token": "ui-test-jwt-token",
                "user": user
            ], url: url)
        }

        // POST /logout — always succeeds.
        if path.hasSuffix("/logout") && method == "POST" {
            return json(["status": "ok"], url: url)
        }

        // GET /chat/unread — returns 0 unreads (also used for validateToken).
        if path.hasSuffix("/chat/unread") && method == "GET" {
            return json(["agent": 0, "human": 0], url: url)
        }

        // GET /chat/history — returns a small seeded conversation.
        if path.contains("/chat/history") && method == "GET" {
            return json([
                "count": 2,
                "messages": [
                    [
                        "id": 1,
                        "role": "human",
                        "content": "Hello from UI test!",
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
                        "content": "Hi! This is a canned agent reply.",
                        "created_at": 1_700_000_060,
                        "read_at": NSNull(),
                        "reply_to_id": NSNull(),
                        "quoted_content": NSNull(),
                        "quoted_role": NSNull(),
                        "files": NSNull()
                    ]
                ]
            ], url: url)
        }

        // POST /chat/send — echoes the sent content back as a human message.
        if path.hasSuffix("/chat/send") && method == "POST" {
            // Best-effort: extract the "content" field from the request body.
            var content = "Sent message"
            if let body = request.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let c = json["content"] as? String {
                content = c
            }
            return json([
                "id": Int.random(in: 100...999),
                "role": "human",
                "content": content,
                "created_at": Int(Date().timeIntervalSince1970),
                "read_at": NSNull(),
                "reply_to_id": NSNull(),
                "quoted_content": NSNull(),
                "quoted_role": NSNull(),
                "files": NSNull()
            ], url: url)
        }

        // GET /chat/status — agent is online.
        if path.hasSuffix("/chat/status") && method == "GET" {
            return json([
                "status": "online",
                "color": "#4ade80",
                "last_seen": Int(Date().timeIntervalSince1970),
                "seconds_ago": 3,
                "text": "3s ago",
                "last_online": NSNull()
            ], url: url)
        }

        // GET /chat/file/:id — return a tiny PNG header as binary.
        if path.contains("/chat/file/") && method == "GET" {
            let data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
            return raw(data, url: url)
        }

        // POST /push/subscribe | /push/unsubscribe — no-op success.
        if path.hasSuffix("/push/subscribe") || path.hasSuffix("/push/unsubscribe") {
            return json(["status": "ok"], url: url)
        }

        // Fallback — empty 200.
        return json(["status": "ok"], url: url)
    }

    private static func json(_ object: Any, url: URL) -> (Data, HTTPURLResponse) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, resp)
    }

    private static func raw(_ data: Data, url: URL) -> (Data, HTTPURLResponse) {
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, resp)
    }

    private static func error(status: Int, body: String, url: URL) -> (Data, HTTPURLResponse) {
        let data = Data(body.utf8)
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, resp)
    }
}
#endif
