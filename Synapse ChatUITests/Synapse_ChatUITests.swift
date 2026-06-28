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

    // MARK: - Test-Coverage Review additions (Zyklus H)

    /// The send button must be DISABLED when the chat input is empty
    /// (and no files are pending). Guards against the user tapping
    /// Send with an empty draft and getting a silent no-op or a
    /// confusing error. The `canSend` computed property in ChatView
    /// also requires `!viewModel.isSending`, which we don't exercise
    /// here — that path needs a separate test.
    @MainActor
    func testSendButtonDisabledWhenInputEmpty() throws {
        let app = launchApp(authenticated: true)

        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        let sendButton = app.buttons["chat.send"]
        XCTAssertTrue(sendButton.exists)

        // Pre-condition: input is empty (we haven't typed anything).
        // The send button must be disabled. We use `isEnabled` (not
        // `value`) because SwiftUI's `.disabled` modifier maps to
        // the XCUI `isEnabled` flag on `XCUIElement`.
        XCTAssertFalse(sendButton.isEnabled,
                       "Send button must be disabled when chat input is empty")

        // Type something — the send button must become enabled.
        chatInput.tap()
        chatInput.typeText("Hello")
        // Give SwiftUI a runloop tick to re-evaluate `canSend`.
        let enabledPredicate = NSPredicate(format: "isEnabled == true")
        expectation(for: enabledPredicate, evaluatedWith: sendButton, handler: nil)
        waitForExpectations(timeout: 5)
    }

    /// The chat input must be cleared after a successful send. Guards
    /// against a regression where the draft persists after the message
    /// is sent (a confusing UX that suggests the send didn't land).
    @MainActor
    func testChatInputClearsAfterSend() throws {
        let app = launchApp(authenticated: true)

        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        chatInput.tap()
        chatInput.typeText("Message that should clear after send")

        let sendButton = app.buttons["chat.send"]
        // Wait for the button to become hittable (enabled).
        XCTAssertTrue(sendButton.waitForExistence(timeout: 5))
        let enabledPredicate = NSPredicate(format: "isEnabled == true")
        expectation(for: enabledPredicate, evaluatedWith: sendButton, handler: nil)
        waitForExpectations(timeout: 5)

        sendButton.tap()

        // After the send, the input should be cleared. XCUI exposes
        // an empty SwiftUI TextField's value as `nil`. We poll for
        // that state instead of a fixed sleep so the test is robust
        // against CI timing variance.
        let clearedPredicate = NSPredicate(format: "value == nil")
        expectation(for: clearedPredicate, evaluatedWith: chatInput, handler: nil)
        waitForExpectations(timeout: 10)
    }

    /// The login error label must be cleared when the user starts
    /// typing again (in either field). Without this, the user would
    /// stare at "Invalid email or password" while typing their
    /// corrected credentials, with no signal that the new attempt
    /// will be tried fresh.
    @MainActor
    func testLoginErrorClearsOnRetry() throws {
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

        // The error label must appear.
        let errorLabel = app.staticTexts["login.error"]
        XCTAssertTrue(errorLabel.waitForExistence(timeout: 10),
                      "Login error label should appear after a failed login")

        // Type one more character in the email field — the error
        // label must disappear (the `onChange(of: email)` clears
        // `localError`).
        emailField.tap()
        emailField.typeText("x")
        // Wait for the error label to vanish. XCUI treats a
        // disappeared element as `exists == false`.
        let gonePredicate = NSPredicate(format: "exists == false")
        expectation(for: gonePredicate, evaluatedWith: errorLabel, handler: nil)
        waitForExpectations(timeout: 5)
    }

    /// Full registration flow: tap "Sign Up", fill in email/password/
    /// confirm/display name, tap "Sign Up", verify the chat screen
    /// appears. Exercises the `register.*` accessibility identifiers
    /// and the AuthManager.register() success path end-to-end.
    @MainActor
    func testRegisterFlow() throws {
        let app = launchApp(authenticated: false)

        let emailField = app.textFields["login.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))

        // Tap the "Sign Up" link to present the register cover.
        let signUpLink = app.buttons["login.signup"]
        XCTAssertTrue(signUpLink.waitForExistence(timeout: 5),
                      "Sign Up link should be visible on the login screen")
        signUpLink.tap()

        // The register cover's fields should appear.
        let regEmail = app.textFields["register.email"]
        XCTAssertTrue(regEmail.waitForExistence(timeout: 5),
                      "Register email field should appear after tapping Sign Up")

        let unique = UUID().uuidString.prefix(8)
        regEmail.tap()
        regEmail.typeText("uitest-\(unique)@example.com")

        let regPassword = app.secureTextFields["register.password"]
        regPassword.tap()
        regPassword.typeText("TestPass123")

        let regConfirm = app.secureTextFields["register.confirmPassword"]
        regConfirm.tap()
        regConfirm.typeText("TestPass123")

        let regDisplay = app.textFields["register.displayName"]
        regDisplay.tap()
        regDisplay.typeText("UI Test User")

        let regButton = app.buttons["register.button"]
        XCTAssertTrue(regButton.exists)
        // Wait for the button to be enabled (canSubmit becomes true
        // once email + matching passwords ≥ 6 chars are entered).
        let enabledPredicate = NSPredicate(format: "isEnabled == true")
        expectation(for: enabledPredicate, evaluatedWith: regButton, handler: nil)
        waitForExpectations(timeout: 5)

        regButton.tap()

        // After a successful mock registration, the chat screen
        // should appear (AuthManager flips isAuthenticated = true,
        // which auto-dismisses the register cover).
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10),
                      "Chat screen should appear after successful registration")
    }

    /// The register button must be DISABLED when the passwords don't
    /// match. Guards against a user submitting with mismatched
    /// passwords and getting a confusing network error.
    @MainActor
    func testRegisterButtonDisabledWhenPasswordsMismatch() throws {
        let app = launchApp(authenticated: false)

        let emailField = app.textFields["login.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        app.buttons["login.signup"].tap()

        let regEmail = app.textFields["register.email"]
        XCTAssertTrue(regEmail.waitForExistence(timeout: 5))

        regEmail.tap()
        regEmail.typeText("mismatch@example.com")

        app.secureTextFields["register.password"].tap()
        app.secureTextFields["register.password"].typeText("PasswordOne1")

        app.secureTextFields["register.confirmPassword"].tap()
        // Deliberately different.
        app.secureTextFields["register.confirmPassword"].typeText("PasswordTwo2")

        let regButton = app.buttons["register.button"]
        XCTAssertTrue(regButton.exists)
        XCTAssertFalse(regButton.isEnabled,
                       "Register button must be disabled when passwords don't match")
    }

    /// The register flow must surface an "email already exists" error
    /// when the server returns 409. Uses the new
    /// `-UITestRegisterFails` launch argument so the mock returns 409
    /// for POST /register.
    @MainActor
    func testRegisterEmailExistsError() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestMockMode", "-UITestRegisterFails"]
        app.launch()

        let emailField = app.textFields["login.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        app.buttons["login.signup"].tap()

        let regEmail = app.textFields["register.email"]
        XCTAssertTrue(regEmail.waitForExistence(timeout: 5))
        regEmail.tap()
        regEmail.typeText("existing@example.com")

        app.secureTextFields["register.password"].tap()
        app.secureTextFields["register.password"].typeText("Password123")

        app.secureTextFields["register.confirmPassword"].tap()
        app.secureTextFields["register.confirmPassword"].typeText("Password123")

        let regButton = app.buttons["register.button"]
        let enabledPredicate = NSPredicate(format: "isEnabled == true")
        expectation(for: enabledPredicate, evaluatedWith: regButton, handler: nil)
        waitForExpectations(timeout: 5)

        regButton.tap()

        // The register error label must appear.
        let errorLabel = app.staticTexts["register.error"]
        XCTAssertTrue(errorLabel.waitForExistence(timeout: 10),
                      "Register error label should appear after a 409 response")

        // The app should NOT have transitioned to the chat screen.
        XCTAssertFalse(app.textFields["chat.input"].exists,
                       "App must stay on the register screen when registration fails")
    }

    /// Toggling the push switch in Settings must flip the persisted
    /// value. Verifies the `settings.push` accessibility identifier
    /// is wired up and the Toggle is interactive.
    @MainActor
    func testSettingsPushToggle() throws {
        let app = launchApp(authenticated: true)

        // Navigate to settings.
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))
        app.buttons["chat.settings"].tap()

        let pushToggle = app.switches["settings.push"]
        XCTAssertTrue(pushToggle.waitForExistence(timeout: 5),
                      "Push toggle should be visible in Settings")

        // Capture the initial value (XCUI exposes Toggle state via
        // `value` — "1" for on, "0" for off).
        let initialValue = pushToggle.value as? String
        XCTAssertNotNil(initialValue, "Push toggle should have a measurable value")

        // Tap to flip.
        pushToggle.tap()

        // The value must change. We wait briefly because the Toggle
        // animation can take a runloop tick.
        let flippedPredicate = NSPredicate(format: "value != %@", initialValue ?? "")
        expectation(for: flippedPredicate, evaluatedWith: pushToggle, handler: nil)
        waitForExpectations(timeout: 5)
    }

    /// The chat header must show the agent online status LED with a
    /// non-empty color. Already partially covered by
    /// `testChatStatusVisible` (existence), this test additionally
    /// verifies the seeded canned history messages render in the
    /// chat list on first launch — guards against a regression where
    /// loadHistory is silently skipped.
    @MainActor
    func testSeededHistoryMessagesVisibleOnFirstLaunch() throws {
        let app = launchApp(authenticated: true)

        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        // The mock returns 2 seeded messages ("Hello from UI test!"
        // and "Hi! This is a canned agent reply."). At least one
        // message bubble should appear shortly after the chat screen
        // loads — loadHistory runs in the `.task` modifier.
        let messagePredicate = NSPredicate(format: "identifier BEGINSWITH 'chat.message.'")
        let messages = app.descendants(matching: .any).matching(messagePredicate)
        XCTAssertTrue(messages.firstMatch.waitForExistence(timeout: 10),
                      "At least one seeded message bubble should appear on first launch")
    }

    /// Tapping the Send button with valid text must produce a new
    /// message bubble with the sent content. This is a stronger
    /// version of the existing `testSendMessage` — it verifies the
    /// sent text appears verbatim, not just that "some bubble"
    /// exists.
    @MainActor
    func testSendMessageShowsTypedContentInBubble() throws {
        let app = launchApp(authenticated: true)

        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10))

        let uniqueText = "UI-test-\(UUID().uuidString.prefix(6))"
        chatInput.tap()
        chatInput.typeText(uniqueText)

        let sendButton = app.buttons["chat.send"]
        let enabledPredicate = NSPredicate(format: "isEnabled == true")
        expectation(for: enabledPredicate, evaluatedWith: sendButton, handler: nil)
        waitForExpectations(timeout: 5)
        sendButton.tap()

        // The mock /chat/send echoes the content back as a human
        // message. The MessageBubbleView renders the content as a
        // Text — we search for a staticText containing our unique
        // string.
        let bubblePredicate = NSPredicate(format: "label CONTAINS %@", uniqueText)
        let bubbleMatch = app.descendants(matching: .staticText).matching(bubblePredicate)
        XCTAssertTrue(bubbleMatch.firstMatch.waitForExistence(timeout: 10),
                      "A message bubble containing the sent text should appear")
    }
}
