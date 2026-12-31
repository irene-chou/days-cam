import XCTest

/// #620／#647／#679: the 文字樣式 page and the viewer's 匯出. Launched with
/// `-UITestOpenExport`, the app opens the newest of five photos straight on
/// its 文字樣式 page (formerly the export page). With `DAYSCAM_UI_SHOT_DIR` in the test runner's
/// environment the B′ screenshots are also written there.
final class ExportUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Seeds one record starting 2026-01-01, then launches on 2026-01-10 with
    /// five photos, one per day ending that day; with `opensExport` the newest
    /// one's export page is up at launch.
    private func launch(opensExport: Bool = true, portrait: Bool = false) {
        let profiles = UUID().uuidString
        let seeding = XCUIApplication()
        seeding.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles]
        seeding.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-01"
        seeding.launch()
        XCTAssertTrue(seeding.openCamera())
        seeding.terminate()

        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles,
                                "-UITestRecordPhotos", "5", "-UITestBindAlbum", "-UITestLongToast"]
        if opensExport { app.launchArguments.append("-UITestOpenExport") }
        // The newest photo is then 3:4 portrait, as on D-7 screen 4.
        if portrait { app.launchArguments.append("-UITestMixedAspects") }
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
        if opensExport {
            XCTAssertTrue(element("exportView").waitForExistence(timeout: 10), "-UITestOpenExport opened the page")
        }
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private var draggableText: XCUIElement { element("overlayTextDraggable") }

    private func shot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let path = ProcessInfo.processInfo.environment["DAYSCAM_UI_SHOT_DIR"], !path.isEmpty {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("PR647_\(name)_\(device).png"))
        }
    }

    /// Asserts `item` is wholly on screen.
    private func assertOnScreen(_ item: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.exists, message, file: file, line: line)
        XCTAssertTrue(app.frame.contains(item.frame), "\(message): \(item.frame) in \(app.frame)", file: file, line: line)
    }

    /// 11: the page's parts are where D-7 screen 4 has them, on 樣式 and 內容.
    func testLayoutMatchesTheDesign() {
        launch(portrait: true)
        // The camera's sheet (#718): the title 文字樣式 is its; the top bar
        // keeps 收起 (#787) and the record's name.
        let title = element("stylePanelTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "文字樣式")
        let subtitle = element("exportSubtitle")
        XCTAssertTrue(subtitle.label.contains("套用到所有照片"), subtitle.label)
        XCTAssertTrue(element("stylePanel").exists)
        let preview = element("exportPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(draggableText.waitForExistence(timeout: 5), "the overlay is drawn and draggable")
        XCTAssertTrue(preview.frame.contains(draggableText.frame), "the overlay sits on the preview")
        XCTAssertEqual(preview.frame.width / app.frame.width, 0.52, accuracy: 0.02, "about 52% of the width")
        XCTAssertEqual(preview.frame.height / preview.frame.width, 4.0 / 3.0, accuracy: 0.03, "the photo's 3:4")
        XCTAssertTrue(app.staticTexts["改動直接存到這本相簿，回檢視頁再匯出"].exists)
        XCTAssertTrue(element("exportCloseButton").isEnabled)
        XCTAssertFalse(app.buttons["panelCollapseButton"].exists, "the panel stays open here")

        // The layer list is first (#718); 疊字 pushes the tabs.
        XCTAssertTrue(app.buttons["layerRowOverlay"].exists && app.buttons["layerRowFilmDate"].exists)
        XCTAssertTrue(app.openLayer("layerRowOverlay", expecting: app.buttons["樣式"]))
        XCTAssertTrue(element("stylePanelTitle").label.contains("疊字"), element("stylePanelTitle").label)

        // 樣式, after the open-time dashed frame (#599) has faded.
        XCTAssertTrue(app.buttons["樣式"].isSelected)
        Thread.sleep(forTimeInterval: 2)
        assertOnScreen(preview, "preview in view")
        assertOnScreen(element("exportCloseButton"), "收起 in view")
        assertOnScreen(app.buttons["內容"], "segmented row in view")
        shot("style")

        app.buttons["內容"].tap()
        XCTAssertTrue(app.buttons["內容"].isSelected)
        Thread.sleep(forTimeInterval: 1)
        assertOnScreen(preview, "preview in view")
        XCTAssertFalse(app.staticTexts["改動直接存到這本相簿，回檢視頁再匯出"].exists, "the note is the layer list's foot only")
        shot("content")
    }

    /// 11: 收起 (#787, formerly the checkmark) is done: the viewer is back,
    /// nothing was exported (no toast, no alert).
    func testCloseReturnsToViewerWithoutExporting() {
        launch()
        let confirm = element("exportCloseButton")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5), "back on the viewer")
        XCTAssertFalse(app.alerts["無法匯出"].exists, "no failure")
        let gone = NSPredicate(format: "exists == false")
        let closed = XCTNSPredicateExpectation(predicate: gone, object: element("exportView"))
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 5), .completed, "the style page closed")
        XCTAssertFalse(element("exportToast").exists, "nothing was exported")
        XCTAssertTrue(element("photoDetailExportButton").isEnabled)
    }

    // MARK: - 收起 is the page's one way out (#787)

    /// Waits for the style page to be gone and the viewer to be back.
    private func assertClosedOnTheViewer(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5), "back on the viewer", file: file, line: line)
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                               object: element("exportView"))
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 5), .completed, "the style page closed",
                       file: file, line: line)
    }

    /// Reopens the style page from the viewer's 文字樣式 key.
    private func reopenStylePage() {
        let style = element("photoDetailStyleButton")
        XCTAssertTrue(style.waitForExistence(timeout: 5))
        style.tap()
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 5))
    }

    /// 787-1, 4, 6: one key closes the page, 收起 at the top left, at least
    /// 44pt each way; the checkmark and the old `exportCancelButton` are
    /// gone, on the layer list and on a layer's page.
    func test_787_1_4_collapseIsTheOnlyCloseKey() {
        launch(portrait: true)
        let close = element("exportCloseButton")
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertEqual(close.label, "收起")
        XCTAssertEqual(close.elementType, .button)
        XCTAssertGreaterThanOrEqual(close.frame.width, 44, "\(close.frame)")
        XCTAssertGreaterThanOrEqual(close.frame.height, 44, "\(close.frame)")
        XCTAssertLessThan(close.frame.midX, app.frame.width / 4, "top left: \(close.frame)")
        XCTAssertFalse(element("stylePanelDoneButton").exists)
        XCTAssertFalse(element("exportCancelButton").exists)
        XCTAssertFalse(app.buttons["完成"].exists, "no checkmark")
        XCTAssertFalse(app.buttons["取消"].exists, "no cancel")
        XCTAssertEqual(element("stylePanelTitle").label, "文字樣式")
        XCTAssertTrue(app.buttons["layerRowOverlay"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        assertOnScreen(close, "收起 in view")
        assertOnScreen(element("stylePanelTitle"), "title in view")
        assertOnScreen(element("stylePanelNote"), "note in view")
        shot("787_6_layer_list")

        XCTAssertTrue(app.openLayer("layerRowOverlay", expecting: app.buttons["樣式"]))
        XCTAssertTrue(app.buttons["panelBackButton"].exists)
        XCTAssertEqual(close.label, "收起")
        XCTAssertGreaterThanOrEqual(close.frame.width, 44, "\(close.frame)")
        XCTAssertGreaterThanOrEqual(close.frame.height, 44, "\(close.frame)")
        XCTAssertFalse(element("stylePanelDoneButton").exists)
        XCTAssertFalse(app.buttons["完成"].exists, "no checkmark on a layer's page")
        Thread.sleep(forTimeInterval: 2)
        assertOnScreen(close, "收起 in view")
        assertOnScreen(app.buttons["panelBackButton"], "back key in view")
        assertOnScreen(element("stylePanelTitle"), "title in view")
        shot("787_6_layer_page")
    }

    /// 787-2: a change made on the layer list is kept when 收起 closes the page.
    func test_787_2_collapseKeepsAChangeOnTheLayerList() {
        launch()
        let toggle = app.switches["layerToggleOverlay"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1", "the harness turned 疊字 on")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        element("exportCloseButton").tap()
        assertClosedOnTheViewer()

        reopenStylePage()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0", "the change was kept")
    }

    /// 787-3: the back key on a layer's page still goes to the layer list;
    /// 收起 pressed on a layer's page closes the whole page and keeps the
    /// change made there.
    func test_787_3_collapseFromALayerPageKeepsTheChange() {
        launch()
        let film = app.switches["layerToggleFilmDate"]
        XCTAssertTrue(film.waitForExistence(timeout: 5))
        film.tap()
        XCTAssertEqual(film.value as? String, "1")
        XCTAssertEqual(app.buttons["layerRowFilmDate"].label, "底片日期，左下角")

        let corner = app.buttons["filmDateCorner_topTrailing"]
        XCTAssertTrue(app.openLayer("layerRowFilmDate", expecting: corner))
        XCTAssertTrue(app.backToLayerList(), "the back key goes to the layer list")
        XCTAssertTrue(element("exportView").exists, "the page stays up")
        XCTAssertEqual(element("stylePanelTitle").label, "文字樣式")

        XCTAssertTrue(app.openLayer("layerRowFilmDate", expecting: corner))
        corner.tap()
        XCTAssertTrue(corner.isSelected, "右上 picked")
        element("exportCloseButton").tap()
        assertClosedOnTheViewer()

        reopenStylePage()
        XCTAssertTrue(app.buttons["layerRowFilmDate"].waitForExistence(timeout: 5), "reopens on the layer list")
        XCTAssertEqual(film.value as? String, "1", "the layer stayed on")
        XCTAssertEqual(app.buttons["layerRowFilmDate"].label, "底片日期，右上角", "the corner was kept")
    }

    /// #679-3, 4: 匯出 opens the export sheet for this one photo; its 匯出
    /// closes it, toasts 已匯出 and stays on the same photo.
    func testViewerExportStaysOnThePhoto() {
        launch(opensExport: false)
        let cell = app.descendants(matching: .any).matching(identifier: "photoCell").element(boundBy: 3)
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
        let exportButton = element("photoDetailExportButton")
        XCTAssertTrue(exportButton.waitForExistence(timeout: 5))
        exportButton.tap()
        XCTAssertTrue(element("batchExportSheet").waitForExistence(timeout: 5), "3 the export sheet")
        XCTAssertEqual(element("batchExportTitle").label, "匯出這張照片")
        XCTAssertTrue(app.staticTexts["另存一張新照片，原圖不動。"].exists)
        XCTAssertFalse(element("batchExportPosition").exists, "3 no ‹ i／M ›")
        XCTAssertFalse(element("batchExportPrevious").exists)
        XCTAssertFalse(element("batchExportNext").exists)
        let start = element("batchExportStartButton")
        XCTAssertEqual(start.label, "匯出")
        start.tap()
        XCTAssertTrue(toastAppears(), "4 已匯出 toast")
        XCTAssertTrue(app.staticTexts["已匯出"].exists)
        XCTAssertFalse(element("batchExportSheet").exists, "4 the sheet closed")
        XCTAssertFalse(element("exportView").exists, "no page change")
        XCTAssertTrue(element("photoDetailTitle").label.contains("第 9 天"), element("photoDetailTitle").label)
    }

    /// The 已匯出 toast stays only 1.6 s, shorter than a `waitForExistence` poll
    /// interval plus the idle wait after a tap, so that call can miss it. Poll
    /// `exists` back to back instead; a slow export still has the full timeout.
    private func toastAppears(timeout: TimeInterval = 20) -> Bool {
        let toast = element("exportToast")
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if toast.exists { return true }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        return false
    }

    private func waitUntilGone(_ item: XCUIElement, timeout: TimeInterval = 8,
                               file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: timeout), .completed, "still there", file: file, line: line)
    }

    /// 8: dragging the text on the preview moves it there, and the record keeps
    /// it: a reopened page shows the text where it was left.
    func testDragOnPreviewMovesAndKeepsThePosition() {
        launch()
        XCTAssertTrue(draggableText.waitForExistence(timeout: 5))
        let preview = element("exportPreview").frame
        let before = draggableText.frame
        let start = draggableText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1,
                    thenDragTo: start.withOffset(CGVector(dx: -preview.width * 0.3, dy: -preview.height * 0.4)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        let moved = draggableText.frame
        XCTAssertLessThan(moved.midX, before.midX - 15, "followed the finger")
        XCTAssertLessThan(moved.midY, before.midY - 15, "followed the finger")

        // 收起 does not roll back (FR-19.4); reopened from the export sheet,
        // the text is still there.
        element("exportCloseButton").tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
        openStylePageFromTheExportSheet()
        XCTAssertTrue(draggableText.waitForExistence(timeout: 5))
        XCTAssertEqual(draggableText.frame.midX, moved.midX, accuracy: 3, "position kept")
        XCTAssertEqual(draggableText.frame.midY, moved.midY, accuracy: 3, "position kept")
    }

    /// Opens the viewer's export sheet, then its 調整文字樣式.
    private func openStylePageFromTheExportSheet() {
        let exportButton = element("photoDetailExportButton")
        XCTAssertTrue(exportButton.waitForExistence(timeout: 5))
        exportButton.tap()
        XCTAssertTrue(element("batchExportSheet").waitForExistence(timeout: 5))
        let link = element("batchExportStyleLink")
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertTrue(link.isEnabled)
        link.tap()
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 5))
    }

    /// #679: the viewer has no 文字樣式 button; the page opens from the
    /// export sheet's 調整文字樣式, and 收起 comes back to the sheet.
    func testStylePageOpensFromTheExportSheet() {
        launch(opensExport: false)
        let cell = app.descendants(matching: .any).matching(identifier: "photoCell").element(boundBy: 3)
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
        XCTAssertFalse(element("styleButton").exists)
        openStylePageFromTheExportSheet()
        let title = element("stylePanelTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "文字樣式")
        element("exportCloseButton").tap()
        XCTAssertTrue(element("batchExportSheet").waitForExistence(timeout: 5), "back on the sheet")
    }

    // MARK: - Panel scrolling (116.5, 116.8 from the camera's panel, #621)

    /// 116.5: dragging down on the style page scrolls it and leaves the page
    /// and the panel as they were (the font list left the panel in #678).
    func testSwipeDownOnTheStylePageKeepsThePanel() {
        launch()
        XCTAssertTrue(app.openLayer("layerRowOverlay", expecting: app.buttons["樣式"]))
        app.buttons["樣式"].tap()
        XCTAssertTrue(app.buttons["stylePreset_classic"].waitForExistence(timeout: 3))
        let page = app.scrollViews.containing(.button, identifier: "boxStateButton").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 3))
        page.swipeUp()
        page.swipeDown()
        page.swipeDown()
        XCTAssertTrue(element("exportView").exists, "116.5 still on the export page")
        XCTAssertTrue(app.buttons["樣式"].exists, "116.5 the panel is still there")
    }

    /// 116.8: scrolled all the way down, the style page's last control (the
    /// size slider) ends above the sheet's bottom edge and can be used (a
    /// layer's page has no note under it, #718).
    func testStylePageLastRowScrollsAboveTheNote() {
        launch()
        XCTAssertTrue(app.openLayer("layerRowOverlay", expecting: app.buttons["樣式"]))
        app.buttons["樣式"].tap()
        let last = app.sliders["字級"]
        XCTAssertTrue(last.waitForExistence(timeout: 3), "116.8 the page has the size slider")
        XCTAssertFalse(app.staticTexts["改動直接存到這本相簿，回檢視頁再匯出"].exists)
        let bottom = element("stylePanel").frame.maxY
        let top = app.buttons["樣式"].frame.maxY + 70
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<4 {
            let from = origin.withOffset(CGVector(dx: 8, dy: bottom - 20))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: top - (bottom - 20))),
                       withVelocity: .fast, thenHoldForDuration: 0.2)
        }
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertLessThanOrEqual(last.frame.maxY, bottom + 1,
                                 "116.8 the last row ends above the sheet's edge — last \(last.frame) edge \(bottom)")
        last.doubleTap()
        XCTAssertTrue(element("exportView").exists, "116.8 the last row can be operated without leaving the page")
        XCTAssertTrue(app.buttons["樣式"].exists)
    }
}
