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
}
