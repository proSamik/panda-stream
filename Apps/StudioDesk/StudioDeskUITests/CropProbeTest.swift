// TEMPORARY — not committed. Probe the screen-crop drag on the real iPad.
import XCTest

final class CropProbeTest: XCTestCase {
    @MainActor
    func testCropDrag() throws {
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["openSettings"].waitForExistence(timeout: 20)); sleep(8)
        app.buttons["openSettings"].tap()
        let editor = app.descendants(matching: .any)["screenCropEditor"]
        let window = app.windows.firstMatch
        for _ in 0 ..< 20 where !(editor.exists && editor.isHittable && editor.frame.maxY < window.frame.maxY - 60) {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        print("EDITOR frame=\(editor.frame) window=\(window.frame) hittable=\(editor.isHittable)")
        let origin = editor.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: 8, dy: 8))
        let end = origin.withOffset(CGVector(dx: editor.frame.width * 0.4, dy: editor.frame.height * 0.4))
        start.press(forDuration: 0.8, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = "after-drag"; a.lifetime = .keepAlways; add(a)
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("screen") || $0.contains("%") }
        print("TEXTS \(texts)")
        app.buttons["doneSettings"].tap(); sleep(3)
        let b = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); b.name = "cropped-preview"; b.lifetime = .keepAlways; add(b)
        app.buttons["openSettings"].tap()
        for _ in 0 ..< 20 where !(editor.exists && editor.isHittable && editor.frame.maxY < window.frame.maxY - 60) {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        app.buttons["Full screen"].firstMatch.tap()
        print("RESET \(app.staticTexts["Full screen"].waitForExistence(timeout: 5))")
        app.buttons["doneSettings"].tap()
    }
}
