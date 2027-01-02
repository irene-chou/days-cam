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

    /// Launches once, on 2026-01-10, with one record starting 2026-01-01 and
    /// five photos, one per day ending that day, and opens the record.
    private func launchWall(mixedAspects: Bool = false, filmDate: Bool = false) {
        let profiles = UUID().uuidString
        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles,
                                "-UITestSeedStartDate", "2026-01-01",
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
    /// switch; 收起 (#787) returns to the same photo.
    func testStyleButtonOpensTheStylePage() {
        launchWall()
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        styleButton().tap()
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["layerToggleOverlay"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["layerToggleFilmDate"].exists)
        shot("pr745-style-page")
        element("exportCloseButton").tap()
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
        element("exportCloseButton").tap()
        XCTAssertTrue(element("photoDetailImage").waitForExistence(timeout: 5))
        waitForTitle(containing: "第 10 天")
    }

    // MARK: - Zoom (#788)

    private var image: XCUIElement { element("photoDetailImage") }

    /// The middle of the photo's page, wherever the zoomed photo reaches.
    private var pageCenter: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    /// Waits until the photo is `factor` times `base` wide, within `tolerance`.
    private func waitForWidth(_ factor: CGFloat, of base: CGFloat, tolerance: CGFloat = 0.1, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(6)
        var width = image.frame.width
        while abs(width / base - factor) > factor * tolerance, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            width = image.frame.width
        }
        XCTAssertEqual(width / base, factor, accuracy: factor * tolerance,
                       "\(message): width \(width), 1× \(base)", file: file, line: line)
    }

    /// Waits until the photo is more than `factor` times `base` wide.
    private func waitForWidth(above factor: CGFloat, of base: CGFloat, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(6)
        var width = image.frame.width
        while width <= base * factor, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            width = image.frame.width
        }
        XCTAssertGreaterThan(width, base * factor, "\(message): width \(width), 1× \(base)", file: file, line: line)
    }

    /// The photo's page between the bars: a pinch on it starts and ends
    /// inside the page, whatever the zoom.
    private var zoomArea: XCUIElement { element("photoDetailZoomArea") }

    /// Drags across the page `times` times, `left` or right.
    private func dragAcross(left: Bool, times: Int = 3) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.85 : 0.15, dy: 0.5))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.15 : 0.85, dy: 0.5))
        for _ in 0..<times {
            from.press(forDuration: 0.05, thenDragTo: to)
        }
    }

    /// #788-1: a pinch enlarges the photo, up to 4×; pinching in never leaves
    /// it smaller than 1×.
    func testPinchZoomsBetweenFitAndFourTimes() {
        launchWall()
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        let fit = image.frame
        // A wide, slow pinch (#835). XCUITest's fingers go from 14pt apart to
        // 14pt × scale, and the zoom only counts what they travel while the
        // app is responsive: a 1.8× pinch lasts a second, and a main-thread
        // stall of that long on a slow runner left the photo at exactly 1×.
        zoomArea.pinch(withScale: 4, velocity: 1)
        waitForWidth(above: 1.2, of: fit.width, "#788-1 larger than 1×")
        XCTAssertLessThanOrEqual(image.frame.width, fit.width * 4.04, "#788-1 at most 4×")
        zoomArea.pinch(withScale: 6, velocity: 6)
        zoomArea.pinch(withScale: 6, velocity: 6)
        waitForWidth(4, of: fit.width, tolerance: 0.02, "#788-1 the limit is 4×")
        zoomArea.pinch(withScale: 0.25, velocity: -2)
        zoomArea.pinch(withScale: 0.25, velocity: -2)
        waitForWidth(1, of: fit.width, tolerance: 0.02, "#788-1 never smaller than 1×")
        zoomArea.pinch(withScale: 0.3, velocity: -2)
        waitForWidth(1, of: fit.width, tolerance: 0.02, "#788-1 a pinch in at 1× springs back")
        XCTAssertEqual(image.frame.midX, fit.midX, accuracy: 1, "back where it was")
        XCTAssertEqual(image.frame.midY, fit.midY, accuracy: 1, "back where it was")
    }

    /// #788-2: a double tap goes to 2×, another back to 1×.
    func testDoubleTapZoomsToTwiceAndBack() {
        launchWall()
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        let fit = image.frame
        pageCenter.doubleTap()
        waitForWidth(2, of: fit.width, "#788-2 a double tap is 2×")
        XCTAssertEqual(image.frame.height / fit.height, 2, accuracy: 0.2, "#788-2 height too")
        pageCenter.doubleTap()
        waitForWidth(1, of: fit.width, tolerance: 0.02, "#788-2 another goes back to 1×")
    }

    /// #788-3: at 1× a swipe pages; zoomed, a drag moves the photo up to its
    /// edge and the page stays.
    func testZoomedDragMovesThePhotoWithoutPaging() {
        launchWall()
        openViewer(cell: 1)
        waitForTitle(containing: "第 7 天")
        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 8 天")
        let fit = image.frame
        pageCenter.doubleTap()
        waitForWidth(2, of: fit.width, "zoomed")
        let before = image.frame
        dragAcross(left: true)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(title.contains("第 8 天"), "#788-3 dragging left does not page: \(title)")
        XCTAssertLessThan(image.frame.minX, before.minX - 20, "#788-3 the photo moved: \(image.frame) from \(before)")
        XCTAssertEqual(image.frame.maxX, fit.maxX, accuracy: 1, "its right edge stops at the page's")
        dragAcross(left: false, times: 4)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(title.contains("第 8 天"), "#788-3 dragging right does not page: \(title)")
        XCTAssertEqual(image.frame.minX, fit.minX, accuracy: 1, "its left edge stops at the page's")
        // Back at 1× the swipe pages again.
        pageCenter.doubleTap()
        waitForWidth(1, of: fit.width, tolerance: 0.02, "1× again")
        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 9 天")
        element("photoDetail").swipeRight()
        waitForTitle(containing: "第 8 天")
    }

    /// #788-4: a page left while zoomed is at 1× when it shows again. A zoomed
    /// photo cannot be swiped away (#788-3), so the page is left through the
    /// wall; paging away at 1× and back keeps 1× too.
    func testZoomIsGoneAfterLeavingThePage() {
        launchWall()
        openViewer(cell: 2)
        waitForTitle(containing: "第 8 天")
        let fit = image.frame
        pageCenter.doubleTap()
        waitForWidth(2, of: fit.width, "zoomed")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(cell(2).waitForExistence(timeout: 5))
        openViewer(cell: 2)
        waitForTitle(containing: "第 8 天")
        waitForWidth(1, of: fit.width, tolerance: 0.02, "#788-4 1× after leaving the viewer")
        // Zoomed and back by double tap, then to the next page and back.
        pageCenter.doubleTap()
        waitForWidth(2, of: fit.width, "zoomed")
        pageCenter.doubleTap()
        waitForWidth(1, of: fit.width, tolerance: 0.02, "1×")
        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 9 天")
        waitForWidth(1, of: fit.width, tolerance: 0.02, "#788-4 the next page is at 1×")
        element("photoDetail").swipeRight()
        waitForTitle(containing: "第 8 天")
        waitForWidth(1, of: fit.width, tolerance: 0.02, "#788-4 1× after paging back")
    }

    /// #788-5: zoomed, 匯出 still opens the export sheet and 刪除 the dialog,
    /// and the photo stays clear of the bars.
    func testBottomBarStillWorksWhileZoomed() {
        launchWall()
        openViewer(cell: 4)
        waitForTitle(containing: "第 10 天")
        let fit = image.frame
        pageCenter.doubleTap()
        waitForWidth(2, of: fit.width, "zoomed")
        let export = element("photoDetailExportButton")
        let delete = element("photoDetailDeleteButton")
        XCTAssertTrue(export.isEnabled && delete.isEnabled, "#788-5 both on")
        XCTAssertTrue(app.frame.contains(export.frame) && app.frame.contains(delete.frame), "#788-5 in view")
        shot("788-5-zoomed-bars")
        export.tap()
        XCTAssertTrue(element("batchExportSheet").waitForExistence(timeout: 5), "#788-5 匯出 opens the sheet")
        waitForLabel(element("batchExportPreview"), containing: "第 10 天")
        element("batchExportCancelButton").tap()
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        openRemoveOrDeleteDialog()
        XCTAssertTrue(app.buttons["從「我的相簿」移除"].exists, "#788-5 刪除 asks remove-or-delete")
        app.buttons.matching(identifier: "removeFromRecordButton").firstMatch.tap()
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 5), "#788-5 the last photo is removed as before")
        XCTAssertFalse(cell(4).exists)
    }

    /// #788-7: a portrait and a landscape photo at 1×, after a double tap and
    /// at the limit, for the B′ screenshots.
    func testScreenshotsOfZoomStates() {
        launchWall(mixedAspects: true)
        for (index, name, day) in [(4, "portrait", "第 10 天"), (3, "landscape", "第 9 天")] {
            openViewer(cell: index)
            waitForTitle(containing: day)
            let fit = image.frame
            XCTAssertEqual(fit.height > fit.width, name == "portrait", "\(name) photo \(fit)")
            XCTAssertTrue(app.frame.contains(fit), "the whole photo shows at 1×")
            Thread.sleep(forTimeInterval: 1.5)
            shot("788-7-\(name)-1-fit")
            // On the overlay at the photo's bottom right, so the shot shows
            // it enlarged.
            image.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.92)).doubleTap()
            waitForWidth(2, of: fit.width, "\(name) 2×")
            let page = zoomArea.frame
            XCTAssertEqual(image.frame.maxX, page.maxX, accuracy: 1, "\(name) 2× shows the photo's right edge")
            XCTAssertLessThanOrEqual(image.frame.maxY, page.maxY + 1, "\(name) 2× shows the photo's bottom edge")
            Thread.sleep(forTimeInterval: 1.5)
            shot("788-7-\(name)-2-doubletap")
            zoomArea.pinch(withScale: 6, velocity: 6)
            zoomArea.pinch(withScale: 6, velocity: 6)
            waitForWidth(4, of: fit.width, tolerance: 0.02, "\(name) 4×")
            // To the bottom right corner, where the overlay is.
            dragAcross(left: true, times: 5)
            let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            for _ in 0..<5 { low.press(forDuration: 0.05, thenDragTo: high) }
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertEqual(image.frame.maxX, page.maxX, accuracy: 1, "\(name) 4× shows the photo's right edge")
            XCTAssertEqual(image.frame.maxY, page.maxY, accuracy: 1, "\(name) 4× shows the photo's bottom edge")
            XCTAssertTrue(title.contains(day), "still the same page: \(title)")
            Thread.sleep(forTimeInterval: 1.5)
            shot("788-7-\(name)-3-max")
            XCTAssertTrue(app.frame.contains(element("photoDetailExportButton").frame), "the bar stays")
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(cell(index).waitForExistence(timeout: 5))
        }
    }
}
