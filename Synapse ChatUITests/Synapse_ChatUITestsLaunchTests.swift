//
//  Synapse_ChatUITestsLaunchTests.swift
//  Synapse ChatUITests
//
//  Created by Michael Schäfer on 25.06.26.
//
//  Measures application launch time. Runs once per UI configuration
//  (device type × OS version) so the median across iterations is a
//  stable regression signal.
//
//  The app is launched with `-UITestMockMode` so the measurement is
//  not skewed by slow network calls during `restoreSession()`.
//

import XCTest

final class Synapse_ChatUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchPerformance() throws {
        // The closure passed to `measure` runs multiple times; the first
        // iteration is a warm-up and the rest are measured.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments += ["-UITestMockMode"]
            app.launch()
        }
    }

    @MainActor
    func testLaunch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestMockMode"]
        app.launch()

        // Take a screenshot of the initial state for the test report.
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Test-Coverage Review additions (Zyklus H)

    /// Captures a screenshot of the authenticated chat screen so a
    /// human reviewer can quickly verify the chat layout, status LED,
    /// seeded history, and input bar render correctly. The screenshot
    /// is attached to the test report with `.keepAlways` lifetime so
    /// it survives across CI runs.
    ///
    /// Pre-authenticated via `-UITestAuthenticated` so the chat
    /// screen is shown immediately (skipping the login flow), and
    /// mock-networked via `-UITestMockMode` so the seeded chat history
    /// loads deterministically.
    @MainActor
    func testAuthenticatedChatScreenScreenshot() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestMockMode", "-UITestAuthenticated"]
        app.launch()

        // Wait for the chat screen to render. The chat input bar is
        // the most reliable indicator that the chat screen is on top
        // (vs. the login screen).
        let chatInput = app.textFields["chat.input"]
        XCTAssertTrue(chatInput.waitForExistence(timeout: 10),
                      "Chat screen should appear when launched authenticated")

        // Give SwiftUI a moment to settle animations (status LED
        // fade-in, message-list layout) before snapping.
        let expectation = XCTestExpectation(description: "Settle animations")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Authenticated Chat Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Captures a screenshot of the login screen so a reviewer can
    /// verify the unauthenticated entry point renders correctly. The
    /// screenshot is attached to the test report.
    @MainActor
    func testLoginScreenScreenshot() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestMockMode"]
        // Deliberately NOT passing -UITestAuthenticated so the app
        // starts on LoginView.
        app.launch()

        let emailField = app.textFields["login.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10),
                      "Login screen should appear when launched unauthenticated")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Login Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
