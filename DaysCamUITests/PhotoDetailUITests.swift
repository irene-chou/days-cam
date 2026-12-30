import XCTest

/// #619／#679: the photo viewer (acceptance 1, 5, 8). With `DAYSCAM_UI_SHOT_DIR` in
/// the test runner's environment the B′ screenshots are also written there.
final class PhotoDetailUITests: XCTestCase {
    /// 44pt rows; the sheet reports its frames about 4% smaller (a sheet scale in the simulator).
    private static let minTapHeight: CGFloat = 42

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Seeds one record starting 2026-01-01, then launches on 2026-01-10 with
    /// five photos, one per day ending that day, and opens the record.
    private func launchWall(mixedAspects: Bool = false, filmDate: Bool = false) {
        let profiles = UUID().uuidString
        let seeding = XCUIApplication()
        seeding.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles]
        seeding.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-01"
        seeding.launch()
        XCTAssertTrue(seeding.openCamera())
        seeding.terminate()

        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles,
                                "-UITestRecordPhotos", "5", "-UITestBindAlbum"]
        if mixedAspects { app.launchArguments.append("-UITestMixedAspects") }
        if filmDate { app.launchArguments += ["-UITestFilmDate", "bottomTrailing"] }
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
        XCTAssertTrue(cell(4).waitForExistence(timeout: 10))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func cell(_ index: Int) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "photoCell").element(boundBy: index)
    }

    private func openViewer(cell index: Int) {
        cell(index).tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
        XCTAssertTrue(element("photoDetailImage").waitForExistence(timeout: 5))
    }

    private var title: String { element("photoDetailTitle").label }

    private func waitForTitle(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element("photoDetailTitle"))
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed,
                       "title was \(title)", file: file, line: line)
    }

    /// The 文字樣式 button at the top right (#774).
    private func styleButton() -> XCUIElement { element("photoDetailStyleButton") }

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

    /// 1: the newest photo opens as 第 10 天 with its own date and time.
    func testNewestPhotoShowsDayAndDate() {
        launchWall()
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        let date = NSPredicate(format: "label MATCHES %@", ".*2026/1/10 [0-9]{2}:[0-9]{2}.*")
        XCTAssertTrue(date.evaluate(with: element("photoDetailTitle")), "1 \(title)")
        XCTAssertFalse(app.staticTexts["疊字只是預覽，照片本身沒有改動"].exists, "2 the caption is gone")
        XCTAssertFalse(element("photoDetailCaption").exists)
    }

    /// #774-2, #774-3: 匯出 is the wide 52pt capsule, 刪除 an icon key of 44pt
    /// or more at its right; 文字樣式 is at the top right. No ⋯.
    func testBottomBarHasWideExportAndStyleSitsTopRight() {
        launchWall(mixedAspects: true)
        openViewer(cell: 4)
        let style = element("photoDetailStyleButton")
        let export = element("photoDetailExportButton")
        let delete = element("photoDetailDeleteButton")
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        XCTAssertTrue(style.exists)
        XCTAssertTrue(delete.exists)
        XCTAssertTrue(export.isEnabled)
        XCTAssertTrue(delete.isEnabled)
        XCTAssertTrue(style.label.contains("文字樣式"), "#774-3 \(style.label)")
        XCTAssertTrue(export.label.contains("匯出"), "#774-3 \(export.label)")
        XCTAssertTrue(delete.label.contains("刪除"), "#774-3 \(delete.label)")
        XCTAssertTrue(export.frame.maxX <= delete.frame.minX + 1,
                      "#774-2 export \(export.frame) delete \(delete.frame)")
        for frame in [style.frame, export.frame, delete.frame] {
            XCTAssertTrue(app.frame.contains(frame), "#774-2 on screen \(frame)")
        }
        XCTAssertEqual(export.frame.height, 52, accuracy: 1, "#774-2 the capsule's height")
        XCTAssertGreaterThan(export.frame.width, app.frame.width / 2, "#774-2 the wide primary action")
        XCTAssertGreaterThanOrEqual(delete.frame.width, 43.5, "#774-2 icon key \(delete.frame)")
        XCTAssertGreaterThanOrEqual(delete.frame.height, 43.5, "#774-2 icon key \(delete.frame)")
        XCTAssertEqual(delete.frame.midY, export.frame.midY, accuracy: 1, "one row")
        // 文字樣式 is in the navigation bar: right half, above the photo.
        let image = element("photoDetailImage").frame
        XCTAssertGreaterThan(style.frame.midX, app.frame.midX, "#774-2 top right \(style.frame)")
        XCTAssertLessThanOrEqual(style.frame.maxY, image.minY + 1, "#774-2 above the photo \(style.frame) \(image)")
        XCTAssertFalse(element("photoDetailMoreButton").exists, "no ⋯")
                XCTAssertFalse(element("exportButton").exists)
        shot("photo-detail-buttons")
    }

    /// #679-5: under the preview, 隱藏文字 above 調整文字樣式; 隱藏文字
    /// takes the text off the preview, reads 顯示文字 and turns
    /// 調整文字樣式 off; pressed again, all is back. Shot with the film date
    /// off, then on.
    func testHideTextOnTheExportSheet() {
        assertHideText(filmDate: false)
    }

    func testHideTextOnTheExportSheetWithFilmDate() {
        assertHideText(filmDate: true)
    }

    private func assertHideText(filmDate: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let suffix = filmDate ? "-filmdate" : ""
        launchWall(mixedAspects: true, filmDate: filmDate)
        openViewer(cell: 4)
        element("photoDetailExportButton").tap()
        XCTAssertTrue(element("batchExportSheet").waitForExistence(timeout: 5), file: file, line: line)
        let hide = element("exportHideTextButton")
        let style = element("batchExportStyleLink")
        let preview = element("batchExportPreview")
        XCTAssertTrue(hide.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(hide.label, "隱藏文字", file: file, line: line)
        XCTAssertLessThan(hide.frame.midY, style.frame.midY, "隱藏文字 above 調整文字樣式", file: file, line: line)
        XCTAssertEqual(hide.frame.midX, style.frame.midX, accuracy: 1, "both centered", file: file, line: line)
        XCTAssertGreaterThanOrEqual(hide.frame.height, Self.minTapHeight, "#698-1", file: file, line: line)
        XCTAssertGreaterThanOrEqual(style.frame.height, Self.minTapHeight, "#698-1", file: file, line: line)
        XCTAssertLessThanOrEqual(hide.frame.maxY, style.frame.minY + 0.5, "#698-1 no overlap", file: file, line: line)
        XCTAssertTrue(app.frame.contains(hide.frame) && app.frame.contains(style.frame), "#698-2 in view",
                      file: file, line: line)
        XCTAssertTrue(style.isEnabled, file: file, line: line)
        waitForLabel(preview, containing: "第 10 天", file: file, line: line)
        XCTAssertTrue(app.frame.contains(element("batchExportStartButton").frame), "匯出 in view",
                      file: file, line: line)
        XCTAssertTrue(app.frame.contains(element("batchExportCancelButton").frame), "取消 in view",
                      file: file, line: line)
        Thread.sleep(forTimeInterval: 1)
        shot("export-single-shown\(suffix)")

        hide.tap()
        waitForLabel(hide, containing: "顯示文字", file: file, line: line)
        XCTAssertFalse(style.isEnabled, "調整文字樣式 is off", file: file, line: line)
        XCTAssertFalse(preview.label.contains("第"), "no text on the preview: \(preview.label)", file: file, line: line)
        Thread.sleep(forTimeInterval: 1)
        shot("export-single-hidden\(suffix)")

        hide.tap()
        waitForLabel(hide, containing: "隱藏文字", file: file, line: line)
        XCTAssertTrue(style.isEnabled, file: file, line: line)
        waitForLabel(preview, containing: "第 10 天", file: file, line: line)
    }

    private func waitForLabel(_ target: XCUIElement, containing text: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: target)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed,
                       "label was \(target.label)", file: file, line: line)
    }

    /// #699-2, #699-3: the top bar still reads 第 N 天, and no pointer bubble
    /// appears.
    func testNoCoachAndHeaderStillShowsDay() {
        launchWall(mixedAspects: true)
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        XCTAssertTrue(element("photoDetailImage").waitForExistence(timeout: 5))
        XCTAssertFalse(element("viewerCoach").waitForExistence(timeout: 2), "3 no bubble")
        XCTAssertFalse(app.buttons["viewerCoachOkButton"].exists, "3 no 知道了")
        shot("photo-detail-plain")
    }

    /// #679-2: 刪除 asks remove-or-delete with the record's name.
    func testDeleteOpensTheRemoveOrDeleteDialog() {
        launchWall()
        openViewer(cell: 4)
        openRemoveOrDeleteDialog()
        XCTAssertTrue(app.staticTexts["要從「我的相簿」移除這張照片，還是從「照片」App 刪除？"].exists)
        XCTAssertTrue(app.buttons["從「我的相簿」移除"].exists)
        XCTAssertTrue(app.buttons["刪除照片"].exists)
        shot("photo-detail-remove-or-delete")
        if app.buttons["取消"].exists { app.buttons["取消"].tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
        XCTAssertTrue(element("photoDetailImage").exists, "cancel changes nothing")
    }

    private func openRemoveOrDeleteDialog() {
        element("photoDetailDeleteButton").tap()
        XCTAssertTrue(app.buttons["刪除照片"].waitForExistence(timeout: 5))
    }

    /// 5: swiping left goes to the next, newer photo, the wall's order.
    func testSwipingFollowsTheWallOrder() {
        launchWall()
        openViewer(cell: 0)
        waitForTitle(containing: "第 6 天")
        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 7 天")
        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 8 天")
        element("photoDetail").swipeRight()
        waitForTitle(containing: "第 7 天")
    }

    /// Removing the last photo from the record returns to a wall without it.
    func testRemovingTheLastPhotoReturnsToTheWall() {
        launchWall()
        openViewer(cell: 4)
        openRemoveOrDeleteDialog()
        app.buttons.matching(identifier: "removeFromRecordButton").firstMatch.tap()
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 5))
        XCTAssertFalse(element("photoDetail").exists)
        XCTAssertFalse(cell(4).exists)
        XCTAssertTrue(cell(3).exists)
    }

    /// 8: a portrait and a landscape photo, for the B′ comparison with D-7.
    func testScreenshotsPortraitAndLandscape() {
        launchWall(mixedAspects: true)
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        let image = element("photoDetailImage")
        XCTAssertTrue(image.frame.height > image.frame.width, "portrait photo")
        XCTAssertTrue(app.frame.contains(image.frame))
        shot("photo-detail-portrait")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(cell(3).waitForExistence(timeout: 5))
        openViewer(cell: 3)
        waitForTitle(containing: "第 9 天")
        let landscape = element("photoDetailImage")
        XCTAssertTrue(landscape.frame.width > landscape.frame.height, "landscape photo")
        XCTAssertTrue(app.frame.contains(landscape.frame))
        shot("photo-detail-landscape")
    }

    /// #745-1 as changed by #774: 文字樣式 is at the top right, above the
    /// bottom bar's 匯出｜刪除, and the page shows the overlay with no switch.
    func testStyleButtonSitsTopRight() {
        launchWall()
        openViewer(cell: 4)
        let style = styleButton()
        XCTAssertTrue(style.waitForExistence(timeout: 5))
        let export = element("photoDetailExportButton").frame
        let delete = element("photoDetailDeleteButton").frame
        XCTAssertTrue(style.frame.maxY <= export.minY && export.maxX <= delete.minX + 1,
                      "1 style \(style.frame) export \(export) delete \(delete)")
        XCTAssertGreaterThan(style.frame.midX, app.frame.midX, "1 right half \(style.frame)")
        XCTAssertTrue(style.label.contains("文字樣式"), "1 \(style.label)")
        XCTAssertTrue((style.value as? String ?? "").isEmpty, "no on/off state")
        XCTAssertTrue(app.frame.contains(style.frame))
        // The UI-test harness turns 疊字 on for the seeded record, so the page
        // shows the overlay with no switch of its own.
        XCTAssertTrue(element("photoDetailImage").exists)
        sleep(2)
        shot("pr745-overlay-on")
    }

    /// #745-2: 文字樣式 opens the style page; its layer list holds the 疊字
    /// switch; the checkmark returns to the same photo.
    func testStyleButtonOpensTheStylePage() {
        launchWall()
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        styleButton().tap()
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["layerToggleOverlay"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["layerToggleFilmDate"].exists)
        shot("pr745-style-page")
        element("stylePanelDoneButton").tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
        waitForTitle(containing: "第 10 天")
    }

    /// #745-4: 疊字 off on the style page, back on the viewer.
    func testStyleSwitchOffThenBack() {
        launchWall()
        openViewer(cell: 4)
        styleButton().tap()
        let toggle = app.switches["layerToggleOverlay"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1", "the harness turned 疊字 on")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        element("stylePanelDoneButton").tap()
        XCTAssertTrue(element("photoDetailImage").waitForExistence(timeout: 5))
        waitForTitle(containing: "第 10 天")
    }
}
