import XCTest

/// #763: a fresh install starts with an empty 相簿 list and a bubble pointing
/// at 「＋」; the first record is named 我的相簿 and opens without the keyboard.
/// With `DAYSCAM_UI_SHOT_DIR` in the test runner's environment the B′
/// screenshots are also written there for the PR.
final class DefaultProfileNameUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // No -UITestSkipOnboarding: that keeps the old seeded 我的相簿.
        app.launchArguments += ["-UITestFreshProfiles", UUID().uuidString, "-UITestRecordPhotos", "0"]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func shot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let path = ProcessInfo.processInfo.environment["DAYSCAM_UI_SHOT_DIR"], !path.isEmpty {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
        }
    }

    /// #763-4: empty state and bubble, no footer; the bubble opens 新增相簿 with
    /// no keyboard; the checkmark leaves one record and no bubble.
    func testFirstRunGuidesToThePlusAndCreatesTheFirstRecord() {
        XCTAssertTrue(element("recordListEmptyState").waitForExistence(timeout: 10), "4 empty state")
        XCTAssertTrue(element("firstRecordTip").exists, "4 bubble")
        XCTAssertFalse(element("recordListFooter").exists, "4 no footer")
        XCTAssertFalse(element("recordRow").exists)
        shot("PR_763_1_empty_with_tip")

        element("firstRecordTip").tap()
        XCTAssertTrue(element("recordEditor").waitForExistence(timeout: 5), "4 the bubble opens 新增相簿")
        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertEqual(nameField.placeholderValue, "我的相簿", "3 first record placeholder")
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1.5), "4 no keyboard")
        shot("PR_763_2_new_record_no_keyboard")

        app.buttons["createRecordButton"].tap()
        XCTAssertTrue(element("wallEmptyState").waitForExistence(timeout: 10), "4 the new record opened")
        app.navigationBars.buttons.firstMatch.tap()
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.hasPrefix("我的相簿"), "4 the record is 我的相簿: \(row.label)")
        XCTAssertFalse(element("firstRecordTip").exists, "4 the bubble is gone")
        XCTAssertFalse(element("recordListEmptyState").exists)
    }

    /// #763-5: backing out of the new record's editor discards it.
    func testBackingOutOfTheFirstRecordShowsTheEmptyStateAgain() {
        XCTAssertTrue(element("firstRecordTip").waitForExistence(timeout: 10))
        app.buttons["新增相簿"].tap()
        XCTAssertTrue(element("recordEditor").waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("recordListEmptyState").waitForExistence(timeout: 5), "5 empty state again")
        XCTAssertTrue(element("firstRecordTip").exists, "5 bubble again")
        XCTAssertFalse(element("recordRow").exists)
    }
}
