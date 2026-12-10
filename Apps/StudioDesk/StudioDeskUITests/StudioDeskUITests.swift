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
    }

    /// Every test starts from a fresh, permission-free UI-testing launch.
    @MainActor
    private func launchApp() {
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, toBe label: String, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    func testStudioShowsSourcesProgramAndFiveScenes() throws {
        launchApp()
        // Left column: raw inputs. Right column: the one merged program.
        XCTAssertTrue(app.otherElements["macMonitor"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["cameraMonitor"].exists)
        XCTAssertTrue(app.otherElements["programMonitor"].exists)
        XCTAssertFalse(app.otherElements["previewMonitor"].exists)
        for id in ["screen", "screen+camera", "camera", "side", "brb"] {
            XCTAssertTrue(app.descendants(matching: .any)["scene.\(id)"].exists, "missing scene \(id)")
        }
    }

    @MainActor
    func testTappingSceneCutsToProgram() throws {
        launchApp()
        let programName = app.staticTexts["programSceneName"]
        XCTAssertTrue(programName.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["scene.camera"].tap()
        XCTAssertTrue(waitForLabel(programName, toBe: "Camera"))
        app.descendants(matching: .any)["scene.screen"].tap()
        XCTAssertTrue(waitForLabel(programName, toBe: "Screen"))
    }

    @MainActor
    func testFollowToggleAndMagnifierSettings() throws {
        launchApp()
        let follow = app.descendants(matching: .any)["followToggle"]
        XCTAssertTrue(follow.waitForExistence(timeout: 10))
        follow.tap()
        app.buttons["openSettings"].tap()                                        // Mac options live in Settings
        let followEnabled = app.switches["followEnabled"]
        for _ in 0 ..< 6 where !followEnabled.waitForExistence(timeout: 2) { app.swipeUp() }   // below the account and stream key
        XCTAssertTrue(followEnabled.exists)
        XCTAssertEqual(app.switches["followEnabled"].value as? String, "1")      // toggled from the top bar
        app.buttons["Magnifier"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Magnification"].waitForExistence(timeout: 5))
        app.buttons["doneSettings"].tap()
    }

    @MainActor
    func testTappingSourcesOpensFloatingPickers() throws {
        launchApp()
        let changeScreen = app.buttons["macChange"]
        XCTAssertTrue(changeScreen.waitForExistence(timeout: 10))
        changeScreen.tap()
        XCTAssertTrue(app.staticTexts["No Mac connected"].waitForExistence(timeout: 5))
        dismissPopover(showing: app.staticTexts["No Mac connected"])

        app.buttons["cameraChange"].tap()
        XCTAssertTrue(app.buttons["Automatic"].waitForExistence(timeout: 5))   // iPad section
        XCTAssertTrue(app.buttons["Off"].exists)
        dismissPopover(showing: app.buttons["Automatic"])

        app.descendants(matching: .any)["audioPicker.iPad mic"].tap()
        XCTAssertTrue(app.switches["macSystemAudioToggle"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["macSystemAudioToggle"].value as? String, "1")      // on by default
    }

    @MainActor
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Closes a floating picker with Done and waits until it is gone (a new popover can't open mid-animation).
    @MainActor
    private func dismissPopover(showing element: XCUIElement) {
        app.buttons["donePicker"].tap()
        XCTAssertTrue(element.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testChatPanelShowsBothPlatforms() throws {
        launchApp()
        let toggle = app.descendants(matching: .any)["chatToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPanel"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["chatEmpty"].exists)
        XCTAssertTrue(app.buttons["chatConnect"].exists)
        // Keep screenshots of the docked chat in both orientations for layout review.
        attachScreenshot("Chat landscape")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.descendants(matching: .any)["chatPanel"].waitForExistence(timeout: 5))
        attachScreenshot("Chat portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        toggle.tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPanel"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testGoLiveNeedsStreamKey() throws {
        launchApp()
        let goLive = app.buttons["goLive"]
        XCTAssertTrue(goLive.waitForExistence(timeout: 10))
        XCTAssertFalse(goLive.isEnabled)
        XCTAssertTrue(app.staticTexts["outputStatus"].label.contains("stream key"))
    }

    @MainActor
    func testSavingStreamKeyEnablesGoLiveWithConfirmation() throws {
        launchApp()
        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.buttons["doneSettings"].waitForExistence(timeout: 5))
        // The Mac sections come first in Settings, so the key field starts below the fold
        // (a Form only creates rows that are on screen).
        let field = app.secureTextFields["streamKeyField"]
        for _ in 0 ..< 8 where !(field.exists && field.isHittable) { app.swipeUp() }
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
        // Full-screen iPads show the dialog as a popover with just its title; narrow windows add the message.
        let confirmation = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Go live on'")).firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSettingsHoldsMacOptions() throws {
        launchApp()
        XCTAssertFalse(app.buttons["openMacPanel"].exists)                      // one Settings button now
        app.buttons["openSettings"].tap()
        let searching = app.descendants(matching: .any)["searchingForMacs"]     // below the account and stream key
        for _ in 0 ..< 6 where !searching.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(searching.exists)
        let zoomEnabled = app.switches["zoomEnabled"]
        for _ in 0 ..< 6 where !zoomEnabled.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(zoomEnabled.exists)
    }

    @MainActor
    func testSettingsShowsStreamKeyHelp() throws {
        launchApp()
        app.buttons["openSettings"].tap()
        let help = app.buttons["streamKeyHelp"]                                  // stream key comes first in Settings
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        for _ in 0 ..< 6 where !help.isHittable { app.swipeUp() }
        help.tap()
        XCTAssertTrue(app.staticTexts["Where do I find my stream key?"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAppearanceSettingOffersSystemLightDark() throws {
        launchApp()
        app.buttons["openSettings"].tap()
        let light = app.buttons["Light"]                                         // near the end of Settings
        for _ in 0 ..< 10 where !(light.exists && light.isHittable) { app.swipeUp() }
        XCTAssertTrue(light.exists)
        XCTAssertTrue(app.buttons["System"].exists)
        XCTAssertTrue(app.buttons["Dark"].exists)
        light.tap()
        XCTAssertTrue(light.isSelected)
        attachScreenshot("Settings light")
        app.buttons["Dark"].tap()
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        attachScreenshot("Settings dark")
        app.buttons["System"].tap()                                              // leave the default behind
        XCTAssertTrue(app.buttons["System"].isSelected)
    }

    @MainActor
    func testSourceMonitorsShowChangeButtons() throws {
        launchApp()
        XCTAssertTrue(app.buttons["macChange"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["cameraChange"].exists)
        XCTAssertTrue(app.staticTexts["STREAM PREVIEW"].exists)
        app.buttons["cameraChange"].tap()
        XCTAssertTrue(app.buttons["Automatic"].waitForExistence(timeout: 5))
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
