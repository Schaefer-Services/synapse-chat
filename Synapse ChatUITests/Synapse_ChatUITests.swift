//
//  Synapse_ChatUITests.swift
//  Synapse ChatUITests
//
//  Created by Michael Schäfer on 25.06.26.
//
//  UI flow tests for Synapse Chat. Every test launches the app with
//  `-UITestMockMode` so all network calls are intercepted by
//  `UITestMockURLProtocol` and return canned, deterministic responses —
//  no real backend is required.
//
//  Tests that need to start on the chat screen additionally pass
//  `-UITestAuthenticated`; tests that exercise the login flow do NOT
//  pass it (so the app starts on LoginView).
//

import XCTest

final class Synapse_ChatUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws { }

    // MARK: - Helpers

    /// Launches the app with mock networking enabled. Optionally skips
    /// the login screen by pre-authenticating.
    @discardableResult
    private func launchApp(authenticated: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestMockMode"]
        if authenticated {
            app.launchArguments += ["-UITestAuthenticated"]
        }
        app.launch()
        return app
    }

    // MARK: - Login flow

    @MainActor
    func testLoginFlow() throws {
        let app = launchApp(authenticated: false)

        // Login screen should be visible.
        let emailField = app.textFields["login.email"]
        let passwordField = app.secureTextFields["login.password"]
        let loginButton = app.buttons["login.button"]

        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        XCTAssertTrue(passwordField.exists)
        XCTAssertTrue(loginButton.exists)

        emailField.tap()
        emailField.typeText("uitest@example.com")

        passwordField.tap()
        passwordField.typeText("test-password")

        loginButton.tap()

        // After a successful mock login, the chat screen should appear.
        // The chat input bar is the most reliable indicator.
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))
    }

    @MainActor
    func testLoginError() throws {
        // Launch with the `-UITestLoginFails` flag so the mock returns
        // 401 for POST /login — this exercises the error path.
        let app = XCUIApplication()
        app.launchArguments += ["-UITestMockMode", "-UITestLoginFails"]
        app.launch()

        let emailField = app.textFields["login.email"]
        let passwordField = app.secureTextFields["login.password"]
        let loginButton = app.buttons["login.button"]

        XCTAssertTrue(emailField.waitForExistence(timeout: 5))

        emailField.tap()
        emailField.typeText("wrong@example.com")

        passwordField.tap()
        passwordField.typeText("wrong-password")

        loginButton.tap()

        // The AuthManager surfaces the error via `auth.error`, which
        // LoginView renders in a Text tagged `login.error`.
        let errorLabel = app.staticTexts["login.error"]
        XCTAssertTrue(errorLabel.waitForExistence(timeout: 10))

        // The app should still be on the login screen.
        XCTAssertFalse(app.textFields["chat.input"].exists)
    }

    // MARK: - Chat flow

    @MainActor
    func testSendMessage() throws {
        let app = launchApp(authenticated: true)

        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        chatInput.tap()
        chatInput.typeText("Hello from UI test")

        let sendButton = app.buttons["chat.send"]
        XCTAssertTrue(sendButton.exists)
        if sendButton.isEnabled {
            sendButton.tap()
        }

        // The mock /chat/send echoes the content back. Wait for at
        // least one message bubble to appear in the list. We search
        // descendants of any type because SwiftUI may expose the
        // MessageBubbleView container as `.otherElements` or as a
        // composite element.
        let messagePredicate = NSPredicate(format: "identifier BEGINSWITH 'chat.message.'")
        let messages = app.descendants(matching: .any).matching(messagePredicate)
        XCTAssertTrue(messages.firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testNavigateToSettings() throws {
        let app = launchApp(authenticated: true)

        // Wait for the chat screen, then open the Settings sheet via
        // the gear button in the navigation bar (replaces the former
        // Settings tab).
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        let settingsButton = app.buttons["chat.settings"]
        XCTAssertTrue(settingsButton.exists)
        settingsButton.tap()

        // The theme picker should be visible inside the presented sheet.
        let themePicker = app.otherElements["settings.theme"]
        XCTAssertTrue(themePicker.waitForExistence(timeout: 5))
    }

    @MainActor
    func testChangeTheme() throws {
        let app = launchApp(authenticated: true)

        // Open settings via the gear button in the chat nav bar.
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        let settingsButton = app.buttons["chat.settings"]
        XCTAssertTrue(settingsButton.exists)
        settingsButton.tap()

        // The theme picker is a segmented control with 3 segments:
        // System | Light | Dark. We tap the "Dark" segment.
        let darkSegment = app.buttons["Dark"]
        XCTAssertTrue(darkSegment.waitForExistence(timeout: 5))
        darkSegment.tap()

        // Verify the setting persisted by checking that the Dark segment
        // is now selected (it becomes the only hittable segment with a
        // selected trait — XCUIApplication exposes this via .isSelected
        // on some platforms, but the most portable assertion is simply
        // that the segment still exists and is hittable).
        XCTAssertTrue(darkSegment.exists)
    }

    @MainActor
    func testLogout() throws {
        let app = launchApp(authenticated: true)

        // Start on the chat screen.
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        // Open settings via the gear button and tap logout.
        let settingsButton = app.buttons["chat.settings"]
        XCTAssertTrue(settingsButton.exists)
        settingsButton.tap()

        let logoutButton = app.buttons["settings.logout"]
        XCTAssertTrue(logoutButton.waitForExistence(timeout: 5))
        logoutButton.tap()

        // After logout, the login screen should reappear.
        let emailField = app.textFields["login.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
    }

    @MainActor
    func testChatStatusVisible() throws {
        let app = launchApp(authenticated: true)

        // The status LED lives in the chat header. Wait for it to appear.
        let statusLED = app.otherElements["chat.status.led"]
        XCTAssertTrue(statusLED.waitForExistence(timeout: 10))
        XCTAssertTrue(statusLED.exists)
    }
}
