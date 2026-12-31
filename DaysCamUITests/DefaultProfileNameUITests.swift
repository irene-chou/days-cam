import XCTest

/// #763, #786: a fresh install starts with an empty 相簿 list and a primary
/// button in the middle; the first record is named 我的相簿 and opens without
/// the keyboard.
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

    /// #786-1, 2, 3, 4: the empty state has its two lines and the primary
    /// button, no bubble and no footer; the button opens 新增相簿 with no
    /// keyboard; the checkmark leaves one record and no empty state.
    func testFirstRunOffersThePrimaryButtonAndCreatesTheFirstRecord() {
        XCTAssertTrue(element("recordListEmptyState").waitForExistence(timeout: 10), "1 empty state")
        XCTAssertTrue(app.staticTexts["還沒有相簿"].exists, "1 title")
        XCTAssertTrue(app.staticTexts["每本相簿從你選的那一天開始算天數"].exists, "1 description")
        let create = app.buttons["createFirstRecordButton"]
        XCTAssertTrue(create.exists, "1 primary button")
        XCTAssertEqual(create.label, "建立第一本相簿")
        XCTAssertFalse(element("firstRecordTip").exists, "1 no bubble")
        XCTAssertFalse(element("recordListFooter").exists, "no footer")
        XCTAssertFalse(element("recordRow").exists)

        let window = app.windows.firstMatch.frame
        let frame = create.frame
        XCTAssertEqual(frame.height, 52, accuracy: 1, "4 height \(frame)")
        XCTAssertLessThan(frame.width, window.width, "4 narrower than the screen \(frame)")
        XCTAssertTrue(window.contains(frame), "4 on screen \(frame) in \(window)")
        XCTAssertEqual(frame.midX, window.midX, accuracy: 1, "centred \(frame)")
        shot("PR_786_1_empty_with_primary_button")

        create.tap()
        XCTAssertTrue(element("recordEditor").waitForExistence(timeout: 5), "2 the button opens 新增相簿")
        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertEqual(nameField.placeholderValue, "我的相簿", "first record placeholder")
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1.5), "no keyboard")
        shot("PR_786_2_new_record_no_keyboard")

        app.buttons["createRecordButton"].tap()
        XCTAssertTrue(element("wallEmptyState").waitForExistence(timeout: 10), "the new record opened")
        app.navigationBars.buttons.firstMatch.tap()
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.hasPrefix("我的相簿"), "the record is 我的相簿: \(row.label)")
        XCTAssertFalse(element("createFirstRecordButton").exists, "3 the primary button is gone")
        XCTAssertFalse(element("recordListEmptyState").exists, "3 the empty state is gone")
    }

    /// #786-2, 3: 「＋」 opens the same editor; backing out of it discards the
    /// record and the empty state is back with its button.
    func testBackingOutOfTheFirstRecordShowsTheEmptyStateAgain() {
        XCTAssertTrue(element("createFirstRecordButton").waitForExistence(timeout: 10))
        app.buttons["addRecordButton"].tap()
        XCTAssertTrue(element("recordEditor").waitForExistence(timeout: 5), "2 「＋」 opens 新增相簿")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("recordListEmptyState").waitForExistence(timeout: 5), "3 empty state again")
        XCTAssertTrue(element("createFirstRecordButton").exists, "3 primary button again")
        XCTAssertFalse(element("recordRow").exists)
    }
}
