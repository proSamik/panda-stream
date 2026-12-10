//
//  StudioSenderUITests.swift
//  StudioSenderUITests
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Runs with -UITesting: secrets stay in memory and no network or capture starts,
//  so the tests need no permissions. Pairing rules are unchanged in that mode.
//

import XCTest

final class StudioSenderUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Every test starts from a fresh, permission-free UI-testing launch.
    @MainActor
    private func launchApp() {
        app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()
    }

    @MainActor
    func testMainWindowShowsWaitingStatus() throws {
        launchApp()
        let window = app.windows["Panda Stream Sender"]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertEqual(window.staticTexts["status"].value as? String ?? window.staticTexts["status"].label, "Waiting for iPad")
    }

    @MainActor
    func testNoTrustedDevicesOnFreshInstall() throws {
        launchApp()
        XCTAssertTrue(app.windows["Panda Stream Sender"].staticTexts["noTrustedDevices"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testExplainsSecurityModel() throws {
        launchApp()
        let note = app.windows["Panda Stream Sender"].staticTexts["securityNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertTrue((note.value as? String ?? note.label).contains("end-to-end encrypted"))
    }

    @MainActor
    func testPermissionsSectionPresent() throws {
        launchApp()
        XCTAssertTrue(app.windows["Panda Stream Sender"].staticTexts["Screen Recording"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["-UITesting"]
            app.launch()
        }
    }
}
