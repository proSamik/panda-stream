// TEMPORARY — not committed. README screenshots (stand-in camera via OBS) + live screen-crop check.
import XCTest

final class ReadmeShotsTest: XCTestCase {
    private var app: XCUIApplication!

    @MainActor private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    @MainActor private func pickCamera(_ name: String) {
        app.buttons["cameraChange"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "camera \(name) not listed")
        row.tap()
        app.buttons["donePicker"].tap()
    }
    @MainActor private func openCropEditor() -> XCUIElement {
        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.buttons["doneSettings"].waitForExistence(timeout: 5))
        let editor = app.descendants(matching: .any)["screenCropEditor"]
        // Small scrolls: a full swipe can fly past the editor.
        let window = app.windows.firstMatch
        for _ in 0 ..< 20 where !(editor.exists && editor.isHittable && editor.frame.maxY < window.frame.maxY - 60) {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        return editor
    }

    @MainActor
    func testReadmeShotsAndCrop() throws {
        app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["cameraChange"].waitForExistence(timeout: 20))
        sleep(6)
        app.buttons["scene.screen+camera"].tap()
        pickCamera("OBS Virtual Camera")
        sleep(8)
        shot("readme-ipad-screen-cam")
        app.buttons["scene.side"].tap(); sleep(3); shot("readme-ipad-side-by-side")
        app.buttons["scene.screen+camera"].tap(); sleep(2)

        // Screen crop: drag the bottom-right corner to about 60 %, check the label, look at the preview.
        let editor = openCropEditor()
        let corner = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.985))
        corner.press(forDuration: 0.6, thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        let label = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '% of the screen'")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), "crop did not change")
        print("CROP \(label.label)")
        shot("crop-settings")
        app.buttons["doneSettings"].tap(); sleep(3)
        shot("crop-preview")

        // Reset the crop and the camera.
        _ = openCropEditor()
        app.buttons["Full screen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Full screen"].waitForExistence(timeout: 5))
        app.buttons["doneSettings"].tap()
        pickCamera("FaceTime HD Camera")
    }
}
