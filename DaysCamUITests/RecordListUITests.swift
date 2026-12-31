import XCTest

/// #617: the 紀錄 list is the first screen (acceptance 1, 2, 3, 5, 6, 9). With
/// `DAYSCAM_UI_SHOT_DIR` in the test runner's environment the B′ screenshots
/// are also written there for the PR.
final class RecordListUITests: XCTestCase {
    private var app: XCUIApplication!
    private var profilesName = ""

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Seeds one default record on 2026-01-01, then launches on 2026-01-10
    /// into the same profile directory, so the record reads "第 10 天".
    private func launch(extra: [String] = []) {
        let profiles = UUID().uuidString
        profilesName = profiles
        let seeding = XCUIApplication()
        seeding.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles]
        seeding.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-01"
        seeding.launch()
        XCTAssertTrue(seeding.openCamera())
        seeding.terminate()

        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestFreshProfiles", profiles] + extra
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Leaves the photo wall for the list with the system back button.
    private func backToList() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["相簿"].waitForExistence(timeout: 5))
    }

    private func shot(_ name: String, screenshot: XCUIScreenshot? = nil) {
        let screenshot = screenshot ?? app.screenshot()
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

    /// 1 and 2: the first screen is the list; without access the count is "—".
    func testColdLaunchShowsTheListWithADash() {
        launch(extra: ["-UITestRecordPhotos", "5", "-UITestPhotoAccess", "denied"])
        XCTAssertTrue(app.navigationBars["相簿"].waitForExistence(timeout: 10), "1 the list is first")
        XCTAssertFalse(app.buttons["快門"].exists, "1 not the camera")
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("今天第 10 天 · —"), "2 \(row.label)")
        XCTAssertTrue(app.buttons["新增相簿"].exists)
        XCTAssertFalse(app.staticTexts["recordListFooter"].exists, "3 denied shows no footer")
        shot("record-list")
    }

    /// 3: with access and a bound album the count shows.
    func testBoundAlbumShowsItsCount() {
        launch(extra: ["-UITestRecordPhotos", "5", "-UITestBindAlbum"])
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("今天第 10 天 · 5 張"), "3 \(row.label)")
        XCTAssertEqual(element("recordListFooter").label, "每本相簿都和「照片」App 裡的同名相簿同步，在那裡加入的照片會自動出現", "3")
        shot("record-list-full")
    }

    /// #782-2: at the largest text size the rows grow.
    func testLargestTextGrowsTheRows() {
        launch(extra: ["-UITestRecordPhotos", "5", "-UITestBindAlbum"])
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let normal = row.frame.height
        app.terminate()

        launch(extra: ["-UITestRecordPhotos", "5", "-UITestBindAlbum",
                       "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let large = element("recordRow")
        XCTAssertTrue(large.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(large.frame.height, normal * 1.3, "#782-2 normal \(normal), largest \(large.frame.height)")
        XCTAssertTrue(element("recordListFooter").exists, "#782-3 the footer is still there")
        shot("record-list-largest-text")
    }

    /// The delete confirmation, worded as before #789 (#789-9).
    private func assertDeletionDialog(named name: String, _ message: String) {
        let text = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS '刪除這本相簿？只從 DaysCam 移除。' AND label CONTAINS '保留'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 3), "\(message) the dialog title and what is kept")
        XCTAssertTrue(app.buttons["刪除「\(name)」"].exists, "\(message) the confirm button names the record")
    }

    /// The empty list with its primary button (#786-3, checked here by #789).
    private func assertEmptyList(_ message: String) {
        XCTAssertTrue(app.navigationBars["相簿"].waitForExistence(timeout: 5), "\(message) on the list")
        XCTAssertTrue(element("recordListEmptyState").waitForExistence(timeout: 5), "\(message) empty state")
        XCTAssertTrue(app.staticTexts["還沒有相簿"].exists, "\(message) title")
        let create = app.buttons["createFirstRecordButton"]
        XCTAssertTrue(create.exists, "\(message) the primary button is back")
        XCTAssertEqual(create.label, "建立第一本相簿", message)
        XCTAssertFalse(element("recordRow").exists, "\(message) no row left")
        XCTAssertFalse(element("recordListFooter").exists, "\(message) no footer")
    }

    /// #789-5, 7, 9: the only record swipes to 編輯 and 刪除; confirming leaves
    /// the empty list, and 「＋」 then starts over with 我的相簿, its wall and
    /// its camera.
    func testTheLastRecordCanBeDeletedFromTheList() {
        launch(extra: ["-UITestRecordPhotos", "0"])
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "recordRow").count, 1)
        row.swipeLeft()
        XCTAssertTrue(app.buttons["刪除"].waitForExistence(timeout: 3), "5 delete for the last record")
        XCTAssertTrue(app.buttons["編輯"].exists, "5 edit is still there")
        shot("PR_789_1_last_record_swipe")
        app.buttons["刪除"].tap()
        assertDeletionDialog(named: "我的相簿", "9")
        shot("PR_789_2_last_record_delete_dialog")
        app.buttons["刪除「我的相簿」"].tap()
        assertEmptyList("5")
        shot("PR_789_3_empty_after_swipe_delete")

        app.buttons["addRecordButton"].tap()
        XCTAssertTrue(element("recordEditor").waitForExistence(timeout: 5), "7 「＋」 opens 新增相簿")
        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertEqual(nameField.placeholderValue, "我的相簿", "7 named like a first record")
        app.buttons["createRecordButton"].tap()
        XCTAssertTrue(element("wallEmptyState").waitForExistence(timeout: 10), "7 the new record's wall")
        XCTAssertTrue(app.openCamera(), "7 the camera opens")
        app.terminate()

        // What was created after the deletion is what a relaunch finds.
        app = XCUIApplication()
        app.launchArguments += ["-UITestFreshProfiles", profilesName, "-UITestRecordPhotos", "0"]
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
        let rows = app.descendants(matching: .any).matching(identifier: "recordRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 1, "7 one record after relaunch")
        XCTAssertTrue(rows.firstMatch.label.hasPrefix("我的相簿"), "7 \(rows.firstMatch.label)")
    }

    /// #789-6: the only record's own page offers ⋯ → 刪除相簿; confirming goes
    /// back to the list, now empty, and it is still empty after a relaunch.
    func testTheLastRecordCanBeDeletedFromItsWall() {
        launch(extra: ["-UITestRecordPhotos", "0"])
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(element("wallMoreButton").waitForExistence(timeout: 10))
        element("wallMoreButton").tap()
        XCTAssertTrue(app.buttons["刪除相簿"].waitForExistence(timeout: 5), "6")
        shot("PR_789_4_wall_menu_last_record")
        app.buttons["刪除相簿"].tap()
        assertDeletionDialog(named: "我的相簿", "6")
        app.buttons["刪除「我的相簿」"].tap()
        assertEmptyList("6")
        XCTAssertFalse(element("wallMoreButton").exists, "6 the record's page is gone")
        shot("PR_789_5_empty_after_wall_delete")
        app.terminate()

        // Release does not seed a list the user emptied (no -UITestSkipOnboarding).
        app = XCUIApplication()
        app.launchArguments += ["-UITestFreshProfiles", profilesName, "-UITestRecordPhotos", "0"]
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
        assertEmptyList("6 after relaunch")
        XCTAssertFalse(app.alerts.firstMatch.exists, "6 no reset alert")
    }

    /// 5 (#617), #789-9: with two records the dialog names the one swiped and
    /// the other stays.
    func testDeletingOneOfTwoRecordsKeepsTheOther() {
        launch(extra: ["-UITestRecordPhotos", "0", "-UITestSecondRecord", "Alpha"])
        let rows = app.descendants(matching: .any).matching(identifier: "recordRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
        let names = rowNames()
        XCTAssertEqual(Set(names), ["Alpha", "我的相簿"])
        rows.element(boundBy: 0).swipeLeft()
        XCTAssertTrue(app.buttons["刪除"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["編輯"].exists)
        shot("record-swipe-actions")
        app.buttons["刪除"].tap()
        assertDeletionDialog(named: names[0], "9")
        shot("record-delete-dialog")
        app.buttons["刪除「\(names[0])」"].tap()
        XCTAssertTrue(app.buttons["刪除「\(names[0])」"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(rowNames(), [names[1]], "the other record stays")
        XCTAssertFalse(element("recordListEmptyState").exists)
    }

    /// 6: add a record named 小寶, tick it, land on its photo wall.
    func testAddingARecordCreatesAndOpensIt() {
        launch(extra: ["-UITestRecordPhotos", "0"])
        XCTAssertTrue(app.buttons["新增相簿"].waitForExistence(timeout: 10))
        app.buttons["新增相簿"].tap()
        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("小寶")
        app.buttons["createRecordButton"].tap()
        XCTAssertTrue(element("wallEmptyState").waitForExistence(timeout: 10), "6 the new record opened")
        backToList()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '小寶'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "6 the record is listed")
    }

    /// 9: denied access disables the album row.
    func testDeniedAccessShowsNeedsPermission() {
        launch(extra: ["-UITestRecordPhotos", "0", "-UITestPhotoAccess", "denied"])
        element("recordRow").tap()
        // The wall opens; get back and edit through the swipe action.
        XCTAssertTrue(element("wallMoreButton").waitForExistence(timeout: 10))
        backToList()
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["編輯"].tap()
        let albumRow = element("albumRow")
        XCTAssertTrue(albumRow.waitForExistence(timeout: 5))
        XCTAssertTrue(albumRow.label.contains("需要「照片」權限"), "5 \(albumRow.label)")
        XCTAssertTrue(albumRow.label.contains("同步到「照片」App"), "5a \(albumRow.label)")
        XCTAssertFalse(element("albumPicker").exists)
        shot("record-editor-denied")
    }

    /// 7 (UI side): pick the fake album, then the create row again.
    func testPickingAnAlbumShowsTheCheckmark() {
        launch(extra: ["-UITestRecordPhotos", "3"])
        element("recordRow").tap()
        XCTAssertTrue(element("wallMoreButton").waitForExistence(timeout: 10))
        backToList()
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["編輯"].tap()
        let albumRow = element("albumRow")
        XCTAssertTrue(albumRow.waitForExistence(timeout: 5))
        albumRow.tap()
        XCTAssertTrue(element("albumPicker").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["「照片」App 相簿"].exists, "picker title")
        let options = app.descendants(matching: .any).matching(identifier: "albumOption")
        XCTAssertTrue(options.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertTrue(options.element(boundBy: 1).label.contains("測試相簿"))
        options.element(boundBy: 1).tap()
        XCTAssertTrue(options.element(boundBy: 1).isSelected)
        shot("album-picker")
    }

    /// 764-4: the album list reads in the background; the picker opens at
    /// once with the create row and a spinner, then lists the albums.
    func testAlbumPickerShowsLoadingThenAlbums() {
        launch(extra: ["-UITestRecordPhotos", "3", "-UITestAlbumListDelay", "6"])
        element("recordRow").tap()
        XCTAssertTrue(element("wallMoreButton").waitForExistence(timeout: 10))
        backToList()
        let row = element("recordRow")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["編輯"].tap()
        let albumRow = element("albumRow")
        XCTAssertTrue(albumRow.waitForExistence(timeout: 5))
        albumRow.tap()
        XCTAssertTrue(element("albumPicker").waitForExistence(timeout: 5))
        let loading = element("albumPickerLoading")
        XCTAssertTrue(loading.waitForExistence(timeout: 3), "764-4 skeleton shown")
        let options = app.descendants(matching: .any).matching(identifier: "albumOption")
        XCTAssertEqual(options.count, 1, "764-4 only the create row while loading")
        XCTAssertTrue(options.firstMatch.label.contains("建立新相簿"), "764-4 \(options.firstMatch.label)")
        shot("album-picker-loading")

        XCTAssertTrue(options.element(boundBy: 1).waitForExistence(timeout: 15), "764-4 albums listed")
        XCTAssertFalse(loading.exists, "764-4 skeleton gone")
        shot("album-picker-loaded")
    }

    // MARK: - Sort order (#767)

    /// The records' names in list order (the prefix of each row's label).
    private func rowNames() -> [String] {
        app.descendants(matching: .any).matching(identifier: "recordRow").allElementsBoundByIndex
            .map { $0.label.components(separatedBy: "，").first ?? $0.label }
    }

    /// Press and hold a row, drag it down: the order changes, the camera-free
    /// list keeps it after a relaunch, and there is no sort button.
    func testLongPressDragReordersAndPersists() {
        launch(extra: ["-UITestRecordPhotos", "0", "-UITestSecondRecord", "Alpha", "-UITestRecordCount", "3"])
        XCTAssertTrue(element("recordRow").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["recordSortButton"].exists, "no sort button")
        let before = rowNames()
        XCTAssertEqual(Set(before), ["Alpha", "Alpha 3", "我的相簿"])

        let rows = app.descendants(matching: .any).matching(identifier: "recordRow")
        let source = rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = rows.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        source.press(forDuration: 1.0, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5)
        let dragged = Array(before.dropFirst()) + [before[0]]
        XCTAssertEqual(rowNames(), dragged, "dragged to the end")

        app.terminate()
        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestFreshProfiles", profilesName]
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
        XCTAssertTrue(element("recordRow").waitForExistence(timeout: 10))
        XCTAssertEqual(rowNames(), dragged, "order kept after relaunch")
    }

    /// B′: a row lifted mid-drag.
    func testDraggingRowShot() {
        launch(extra: ["-UITestRecordPhotos", "0", "-UITestSecondRecord", "Alpha", "-UITestRecordCount", "3"])
        XCTAssertTrue(element("recordRow").waitForExistence(timeout: 10))
        let rows = app.descendants(matching: .any).matching(identifier: "recordRow")
        let source = rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = rows.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // The press call blocks until the finger is lifted, so the picture is
        // taken from another queue while it is still held.
        let held = expectation(description: "screenshot while held")
        var duringDrag: XCUIScreenshot?
        DispatchQueue.global().asyncAfter(deadline: .now() + 3.0) {
            duringDrag = XCUIScreen.main.screenshot()
            held.fulfill()
        }
        source.press(forDuration: 1.0, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 4.0)
        wait(for: [held], timeout: 10)
        shot("record-drag", screenshot: duringDrag)
    }
}
