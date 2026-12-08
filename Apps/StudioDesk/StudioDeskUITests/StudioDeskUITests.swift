//
//  StudioDeskUITests.swift
//  StudioDeskUITests
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Runs with -UITesting: stores in memory, no camera/mic/network, so the studio UI
//  can be driven on the simulator. Security rules are unchanged in that mode.
//

import XCTest

final class StudioDeskUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()
    }

    @MainActor
    func testStudioShowsMonitorsAndFiveScenes() throws {
        XCTAssertTrue(app.otherElements["previewMonitor"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["programMonitor"].exists)
        for id in ["screen", "screen+camera", "camera", "side", "brb"] {
            XCTAssertTrue(app.descendants(matching: .any)["scene.\(id)"].exists, "missing scene \(id)")
        }
    }

    @MainActor
    func testTappingSceneCutsToProgram() throws {
        let programName = app.staticTexts["programSceneName"]
        XCTAssertTrue(programName.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["scene.brb"].tap()
        XCTAssertTrue(app.staticTexts["programSceneName"].label == "Be Right Back")
        XCTAssertEqual(app.staticTexts["previewSceneName"].label, "Screen + Cam") // old program moves to preview
    }

    @MainActor
    func testGoLiveNeedsStreamKey() throws {
        let goLive = app.buttons["goLive"]
        XCTAssertTrue(goLive.waitForExistence(timeout: 10))
        XCTAssertFalse(goLive.isEnabled)
        XCTAssertTrue(app.staticTexts["outputStatus"].label.contains("stream key"))
    }

    @MainActor
    func testSavingStreamKeyEnablesGoLiveWithConfirmation() throws {
        app.buttons["openSettings"].tap()
        let field = app.secureTextFields["streamKeyField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("live_test_key_123\n") // Return saves, like the Save Key button
        XCTAssertTrue(app.descendants(matching: .any)["streamKeySaved"].waitForExistence(timeout: 5))
        app.buttons["doneSettings"].tap()

        let goLive = app.buttons["goLive"]
        XCTAssertTrue(goLive.waitForExistence(timeout: 5))
        XCTAssertTrue(goLive.isEnabled)
        goLive.tap()
        // Going live always asks first; the test never confirms, so nothing is streamed.
        let warning = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'visible to viewers'")).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
    }

    @MainActor
    func testMacPanelSearchesAndShowsZoomSettings() throws {
        app.buttons["openMacPanel"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["searchingForMacs"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["zoomEnabled"].exists)
        app.buttons["doneMac"].tap()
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
