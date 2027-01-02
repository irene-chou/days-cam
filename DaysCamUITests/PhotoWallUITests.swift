import XCTest

/// #618: the photo wall (acceptance 1, 7, 11, 12, 13); #648: selection
/// mode (acceptance 1–3, 5, 7, 8, 11, 12, 13). With
/// `DAYSCAM_UI_SHOT_DIR` in the test runner's environment the B′ screenshots
/// are also written there for the PR.
final class PhotoWallUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Seeds one record starting 2026-01-01, then launches on 2026-01-10 with
    /// `photos` generated photos, one per day ending that day, all in the
    /// record's album, and opens the record.
    private func launchWall(photos: Int, startDate: String = "2026-01-01", arguments: [String] = []) {
        let profiles = UUID().uuidString
        let seeding = XCUIApplication()
        seeding.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles]
        seeding.launchEnvironment["DAYSCAM_FAKE_TODAY"] = startDate
        seeding.launch()
        XCTAssertTrue(seeding.openCamera())
        seeding.terminate()

        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles,
                                "-UITestRecordPhotos", "\(photos)", "-UITestBindAlbum"] + arguments
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func dayLabels() -> [String] {
        let labels = app.descendants(matching: .any).matching(identifier: "photoDayLabel")
        return (0..<labels.count).map { labels.element(boundBy: $0).label }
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

    /// 1, 13: five photos run 第 6 天 … 第 10 天 oldest to newest.
    func testWallMarksEachPhotoOldestToNewest() {
        launchWall(photos: 5)
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "photoCell").element(boundBy: 4).waitForExistence(timeout: 5))
        XCTAssertEqual(dayLabels(), ["第 6 天", "第 7 天", "第 8 天", "第 9 天", "第 10 天"], "1")
        XCTAssertFalse(element("comparisonBannerOpen").exists, "#725-1 four days apart, no card")
        XCTAssertTrue(element("addPhotosButton").exists)
        XCTAssertEqual(app.buttons["addPhotosButton"].label, "加入照片", "1")
        XCTAssertTrue(app.buttons["wallCameraButton"].label.contains("拍照"), "1")
        // #774-1: 拍照 is the wide 52pt capsule right of the 加入照片 icon key.
        let add = app.buttons["addPhotosButton"].frame
        let camera = app.buttons["wallCameraButton"].frame
        XCTAssertTrue(add.maxX <= camera.minX + 1, "#774-1 add \(add) camera \(camera)")
        XCTAssertGreaterThanOrEqual(add.width, 43.5, "#774-1 \(add)")
        XCTAssertGreaterThanOrEqual(add.height, 43.5, "#774-1 \(add)")
        XCTAssertEqual(camera.height, 52, accuracy: 1, "#774-1 the capsule's height")
        XCTAssertGreaterThan(camera.width, app.frame.width / 2, "#774-1 the wide primary action")
        XCTAssertTrue(app.frame.contains(add) && app.frame.contains(camera), "#774-1 on screen")
        shot("photo-wall")
    }

    /// 7: with more photos than fit, the wall opens on the newest.
    func testWallOpensScrolledToTheNewestPhoto() {
        launchWall(photos: 60)
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 10))
        let newest = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'photoDayLabel' AND label == '第 10 天'")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 5), "7")
        // The label exists as soon as its cell is built, which can be before
        // the wall has settled on the bottom: poll, with a limit, until the
        // newest is on screen and the oldest is gone, then assert both (#827).
        let oldest = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'photoDayLabel' AND label == '前 50 天'")).firstMatch
        var newestFrame = CGRect.zero
        var newestOnScreen = false
        var oldestExists = true
        let deadline = Date().addingTimeInterval(5)
        repeat {
            newestFrame = newest.exists ? newest.frame : .zero
            newestOnScreen = !newestFrame.isEmpty && app.frame.contains(newestFrame)
            oldestExists = oldest.exists
            if newestOnScreen && !oldestExists { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        XCTAssertTrue(newestOnScreen, "7 the newest is on screen: \(newestFrame) in \(app.frame)")
        XCTAssertFalse(oldestExists, "7 the oldest is scrolled away")
    }

    /// 11: the menu offers the two record actions and nothing else.
    func testMenuHasOnlyEditAndDelete() {
        launchWall(photos: 3)
        XCTAssertTrue(element("wallMoreButton").waitForExistence(timeout: 10))
        element("wallMoreButton").tap()
        XCTAssertTrue(app.buttons["日期設定"].waitForExistence(timeout: 5), "11")
        XCTAssertTrue(app.buttons["刪除相簿"].exists, "11")
        shot("wall-more-menu")
        XCTAssertFalse(app.buttons["匯出"].exists)
    }

    /// 12, 13: an empty album shows the empty state and the add button.
    func testEmptyAlbumShowsTheEmptyState() {
        launchWall(photos: 0)
        XCTAssertTrue(element("wallEmptyState").waitForExistence(timeout: 10), "12")
        XCTAssertTrue(app.staticTexts["還沒有照片"].exists, "12")
        XCTAssertTrue(app.staticTexts["用相機拍一張，或在「照片」App 把照片加入「我的相簿」，會自動出現在這裡"].exists,
                      "12, #651-15")
        XCTAssertTrue(element("addPhotosButton").exists, "12")
        XCTAssertTrue(element("wallSelectButton").exists, "#648-12")
        shot("photo-wall-empty")
        element("wallSelectButton").tap()
        XCTAssertFalse(element("wallCancelSelectionButton").waitForExistence(timeout: 2), "#648-12 選取 is off")
    }

    // MARK: - Busy capsule while adding photos (#805)

    private func assertFullyOnScreen(_ target: XCUIElement, _ message: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(target.frame), "\(message): \(target.frame) in \(window)", file: file, line: line)
    }

    /// #805-4: while the picked photos are being added the busy capsule
    /// reads "正在加入 N 張照片…" and 加入照片 is off; then the capsule goes,
    /// the photos are on the wall and 加入照片 works again.
    func test_805_4_addingPhotosShowsTheBusyCapsule() {
        launchWall(photos: 3, arguments: ["-UITestAddPhotosPick", "2", "-UITestAddPhotosDelay", "6"])
        let add = app.buttons["addPhotosButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertEqual(dayLabels().count, 3)
        XCTAssertTrue(add.isEnabled, "4 on before")
        XCTAssertFalse(element("busyToast").exists, "4 no capsule before")

        add.tap()
        let busy = element("busyToast")
        XCTAssertTrue(busy.waitForExistence(timeout: 3), "4 capsule shown")
        XCTAssertEqual(busy.label, "正在加入 2 張照片…", "4")
        XCTAssertFalse(add.isEnabled, "4 加入照片 off while adding")
        XCTAssertEqual(dayLabels().count, 3, "4 not added yet")
        assertFullyOnScreen(busy, "4")

        XCTAssertTrue(busy.waitForNonExistence(timeout: 15), "4 capsule gone")
        XCTAssertEqual(dayLabels().count, 5, "4 the two photos are on the wall")
        XCTAssertTrue(add.isEnabled, "4 加入照片 back on")
        XCTAssertFalse(element("wallToast").exists, "no success toast")
    }

    /// #805-5 (B′): the busy capsule over the wall with a three-digit count,
    /// whole and on one line.
    func test_805_5_busyCapsuleScreens() {
        launchWall(photos: 9, arguments: ["-UITestAddPhotosPick", "128", "-UITestAddPhotosDelay", "8"])
        let add = app.buttons["addPhotosButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let busy = element("busyToast")
        XCTAssertTrue(busy.waitForExistence(timeout: 3), "5")
        XCTAssertEqual(busy.label, "正在加入 128 張照片…", "5")
        assertFullyOnScreen(busy, "5")
        let text = app.staticTexts["正在加入 128 張照片…"]
        if text.exists { XCTAssertLessThan(text.frame.height, 24, "5 one line") }
        shot("805_5_busy-toast-adding-128")
        XCTAssertTrue(busy.waitForNonExistence(timeout: 20), "5")
    }

    /// #805-5 (B′): the finished toast in the same place, to compare the two.
    func test_805_5_toastForComparisonScreen() {
        launchWall(photos: 9, arguments: ["-UITestLongToast"])
        enterSelection()
        cell(0).tap()
        waitForTitle(containing: "已選 1 張")
        element("wallDeleteButton").tap()
        let remove = app.buttons.matching(identifier: "removeFromRecordButton").firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let toast = element("wallToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        assertFullyOnScreen(toast, "5")
        shot("805_5_toast-for-comparison")
    }

    // MARK: - Selection (#648)

    private func cell(_ index: Int) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "photoCell").element(boundBy: index)
    }

    private var wallTitle: XCUIElement { element("wallTitle") }

    private func waitForTitle(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: wallTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed,
                       "title has \(text), was \(wallTitle.label)", file: file, line: line)
    }

    private func enterSelection() {
        XCTAssertTrue(element("wallSelectButton").waitForExistence(timeout: 10))
        XCTAssertTrue(cell(0).waitForExistence(timeout: 5))
        element("wallSelectButton").tap()
        XCTAssertTrue(element("wallCancelSelectionButton").waitForExistence(timeout: 5))
    }

    /// 1–3: 選取 sits left of ⋯; selection shows 全選・選取照片・取消 over a
    /// disabled 匯出｜刪除; a tap ticks without opening the viewer; 全選 and
    /// 取消 work.
    func testSelectionModeTicksAndClears() {
        launchWall(photos: 5)
        XCTAssertTrue(element("wallSelectButton").waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(element("wallSelectButton").frame.maxX, element("wallMoreButton").frame.minX, "1")
        shot("photo-wall-select-button")
        enterSelection()
        XCTAssertTrue(element("wallSelectAllButton").exists, "1")
        XCTAssertEqual(element("wallSelectAllButton").label, "全選")
        waitForTitle(containing: "選取照片")
        XCTAssertFalse(element("wallMoreButton").exists, "1 no ⋯ while selecting")
        XCTAssertFalse(element("wallExportButton").isEnabled, "1")
        XCTAssertFalse(element("wallDeleteButton").isEnabled, "1")

        cell(1).tap()
        waitForTitle(containing: "已選 1 張")
        XCTAssertTrue(cell(1).label.contains("已選取"), "2 \(cell(1).label)")
        XCTAssertFalse(element("photoDetail").exists, "2 no viewer")
        cell(3).tap()
        waitForTitle(containing: "已選 2 張")
        XCTAssertTrue(element("wallExportButton").isEnabled)
        XCTAssertTrue(element("wallDeleteButton").isEnabled)
        shot("photo-wall-selecting")

        element("wallSelectAllButton").tap()
        waitForTitle(containing: "已選 5 張")
        XCTAssertEqual(element("wallSelectAllButton").label, "取消全選", "3")
        element("wallSelectAllButton").tap()
        waitForTitle(containing: "選取照片")

        cell(0).tap()
        element("wallCancelSelectionButton").tap()
        XCTAssertTrue(element("wallSelectButton").waitForExistence(timeout: 5), "3")
        XCTAssertTrue(element("wallMoreButton").exists)
        XCTAssertFalse(cell(0).label.contains("已選取"))
    }

    /// 5: sliding sideways across a row ticks the whole row.
    func testSlidingAcrossARowTicksIt() {
        launchWall(photos: 6)
        enterSelection()
        let start = cell(0).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let end = cell(2).coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        waitForTitle(containing: "已選 3 張")
        XCTAssertTrue(cell(0).label.contains("已選取"))
        XCTAssertTrue(cell(2).label.contains("已選取"))
        XCTAssertFalse(cell(3).label.contains("已選取"))
    }

    /// #681-2: a slide that starts in the 2pt gap between cells still selects,
    /// from the nearest cell.
    func testSlideStartingInAGapTicks() {
        launchWall(photos: 6)
        enterSelection()
        let gap = cell(0).coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 1, dy: 0))
        let end = cell(2).coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        gap.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        waitForTitle(containing: "已選")
        XCTAssertTrue(cell(2).label.contains("已選取"))
    }

    /// #681-5: while selecting, a vertical drag still scrolls and ticks nothing.
    func testVerticalDragScrollsWhileSelecting() {
        launchWall(photos: 60)
        enterSelection()
        let newest = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'photoDayLabel' AND label == '第 10 天'")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        let before = newest.frame.minY
        let wall = element("photoWall")
        let top = wall.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let bottom = wall.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertTrue(!newest.exists || newest.frame.minY > before + 50, "scrolled toward older photos")
        waitForTitle(containing: "選取照片")
    }

    /// 7, 8: two ticked → the dialog names 2; cancel keeps everything;
    /// 從「…」移除 removes both without asking, toasts and leaves selection.
    func testDeleteDialogThenRemoveTwo() {
        // The toast stays long enough for the wait to see it.
        launchWall(photos: 5, arguments: ["-UITestLongToast"])
        enterSelection()
        cell(0).tap()
        waitForTitle(containing: "已選 1 張")
        element("wallDeleteButton").tap()
        XCTAssertTrue(app.buttons["刪除照片"].waitForExistence(timeout: 5), "7 one photo")
        XCTAssertTrue(app.staticTexts["要從「我的相簿」移除這張照片，還是從「照片」App 刪除？"].exists, "7")
        dismissDialog()

        cell(1).tap()
        waitForTitle(containing: "已選 2 張")
        element("wallDeleteButton").tap()
        XCTAssertTrue(app.buttons["刪除 2 張照片"].waitForExistence(timeout: 5), "7")
        XCTAssertTrue(app.staticTexts["要從「我的相簿」移除這 2 張照片，還是從「照片」App 刪除？"].exists, "7")
        XCTAssertTrue(app.buttons["從「我的相簿」移除"].exists, "7")
        shot("photo-wall-remove-or-delete")
        dismissDialog()
        waitForTitle(containing: "已選 2 張")
        XCTAssertTrue(cell(4).exists, "8 cancel changes nothing")

        element("wallDeleteButton").tap()
        let remove = app.buttons.matching(identifier: "removeFromRecordButton").firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let toast = element("wallToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "8")
        XCTAssertTrue(app.staticTexts["已從相簿移除 2 張"].exists, "8")
        XCTAssertTrue(element("wallSelectButton").waitForExistence(timeout: 5), "8 selection ended")
        XCTAssertFalse(cell(3).exists, "8 two fewer")
        XCTAssertTrue(cell(2).exists)
    }

    private func dismissDialog() {
        let cancel = app.sheets.firstMatch.buttons["取消"]
        if cancel.exists {
            cancel.tap()
        } else {
            // A popover-style dialog has no 取消; a tap outside dismisses it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        }
        XCTAssertFalse(app.buttons["從「我的相簿」移除"].waitForExistence(timeout: 1))
        XCTAssertTrue(element("wallCancelSelectionButton").waitForExistence(timeout: 5))
    }

    /// 11: under limited access the notice stays while selecting.
    func testLimitedNoticeStaysWhileSelecting() {
        launchWall(photos: 5, arguments: ["-UITestPhotoAccess", "limited"])
        XCTAssertTrue(element("limitedAccessBanner").waitForExistence(timeout: 10))
        enterSelection()
        cell(0).tap()
        waitForTitle(containing: "已選 1 張")
        XCTAssertTrue(element("limitedAccessBanner").exists, "11")
        shot("photo-wall-selecting-limited")
    }

    /// #680-1, 3, 9: three photos held only by the record show the notice
    /// over the wall; 加進相簿 toasts and the notice goes, the wall unchanged.
    func testAlbumSyncNoticeAddsTheFallbackPhotos() {
        launchWall(photos: 5, arguments: ["-UITestFallbackPhotos", "3", "-UITestLongToast"])
        let notice = element("wallAlbumSyncNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "1")
        XCTAssertTrue(app.staticTexts["3 張照片還不在「照片」App 裡的「我的相簿」"].exists, "1")
        XCTAssertTrue(app.staticTexts["開放完整權限前拍的"].exists, "1")
        let button = element("wallAlbumSyncButton")
        XCTAssertTrue(button.isHittable, "9")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(notice.frame), "9")
        shot("album-sync-notice")

        button.tap()
        let toast = element("wallToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "3")
        XCTAssertEqual(toast.label, "已將 3 張加進「照片」App 裡的「我的相簿」", "3")
        shot("album-sync-done")
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5), "3")
        XCTAssertEqual(dayLabels().count, 5, "#680-8")
    }

    // MARK: - #722 unit text on the wall

    private func newestDayLabel() -> XCUIElement {
        let labels = app.descendants(matching: .any).matching(identifier: "photoDayLabel")
        return labels.element(boundBy: labels.count - 1)
    }

    /// #722-5, 7: month + day record, start 2025-10-05, newest photo 2026-01-10:
    /// the cell prints the full "N 個月又 M 天" and VoiceOver reads it whole,
    /// with "，已選取" while selecting.
    func testWallPrintsMonthsAndDays() {
        launchWall(photos: 5, startDate: "2025-10-05", arguments: ["-UITestDisplayUnits", "month,day"])
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 10))
        let label = dayLabels().last ?? ""
        XCTAssertTrue(label.contains("3 個月又"), "5 \(label)")
        shot("wall-months-days")
        enterSelection()
        cell(4).tap()
        XCTAssertEqual(cell(4).label, "\(label)，已選取", "7")
        shot("wall-months-days-selecting")
    }

    /// #722-6: year, month, week, day on near day 400 steps down to a shorter text.
    func testWallShortensDayFourHundred() {
        launchWall(photos: 5, startDate: "2024-12-02",
                   arguments: ["-UITestDisplayUnits", "year,month,week,day"])
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 10))
        let label = dayLabels().last ?? ""
        XCTAssertTrue(label.hasPrefix("1 年"), "6 \(label)")
        shot("wall-day-400")
    }

    // MARK: - #725 comparison card

    /// The card starts expanded whatever an earlier test left in the app's defaults.
    private func launchComparisonWall(arguments: [String] = []) {
        launchWall(photos: 10, arguments: ["-dayscam.comparison.collapsed", "NO"] + arguments)
    }

    private var comparisonOpen: XCUIElement { element("comparisonBannerOpen") }

    /// #725-1, 2: ten photos nine days apart show 第 1 天 → 第 10 天 over the
    /// wall; selection hides the card and 取消 brings it back.
    func testComparisonCardShowsAndHidesWhileSelecting() {
        launchComparisonWall()
        XCTAssertTrue(comparisonOpen.waitForExistence(timeout: 10), "1")
        XCTAssertEqual(comparisonOpen.label, "對比圖，第 1 天 → 第 10 天，對比圖已準備好，點開預覽與匯出", "1")
        XCTAssertEqual(dayLabels().count, 10, "the card's thumbnails are not wall cells")
        XCTAssertLessThan(comparisonOpen.frame.maxY, cell(0).frame.minY, "over the wall")

        // A hidden element can still be queried by XCUITest, so check
        // behavior: while selecting, a tap where the card was opens nothing.
        let cardCenter = comparisonOpen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let firstCellTop = cell(0).frame.minY
        enterSelection()
        // The hidden card keeps its slot: the wall must not slide under it,
        // where the tap below would tick a photo (#793).
        XCTAssertEqual(cell(0).frame.minY, firstCellTop, accuracy: 1, "2 the wall stays put while selecting")
        cardCenter.tap()
        XCTAssertFalse(element("comparisonSheet").waitForExistence(timeout: 2), "2 hidden while selecting")
        waitForTitle(containing: "選取照片")
        element("wallCancelSelectionButton").tap()
        XCTAssertTrue(element("wallSelectButton").waitForExistence(timeout: 5))
        comparisonOpen.tap()
        XCTAssertTrue(element("comparisonSheet").waitForExistence(timeout: 5), "2 back after 取消")
    }

    /// #725-6: the left half opens the picker; choosing 第 4 天 brings it back
    /// to the preview; closing and reopening returns to 第 1 天.
    func testComparisonSwapsALeftPhotoUntilClosed() {
        launchComparisonWall()
        XCTAssertTrue(comparisonOpen.waitForExistence(timeout: 10))
        comparisonOpen.tap()
        let left = element("comparisonLeftTile")
        XCTAssertTrue(left.waitForExistence(timeout: 5))
        XCTAssertEqual(left.label, "左邊照片，第 1 天，點兩下換照片")
        XCTAssertEqual(element("comparisonRightTile").label, "右邊照片，第 10 天，點兩下換照片")
        left.tap()

        let picker = element("comparisonPicker")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "6")
        let fourth = picker.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'photoCell' AND label == '第 4 天'")).firstMatch
        XCTAssertTrue(fourth.waitForExistence(timeout: 5), "6")
        let current = picker.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'photoCell' AND label == '第 1 天，已選取'")).firstMatch
        XCTAssertTrue(current.exists, "6 the current photo is ticked")
        fourth.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "6 back to the preview")
        let swapped = NSPredicate(format: "label == '左邊照片，第 4 天，點兩下換照片'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: swapped, object: left)], timeout: 5),
                       .completed, "6 \(left.label)")

        element("comparisonCancelButton").tap()
        XCTAssertTrue(element("comparisonSheet").waitForNonExistence(timeout: 5))
        comparisonOpen.tap()
        XCTAssertTrue(left.waitForExistence(timeout: 5))
        XCTAssertEqual(left.label, "左邊照片，第 1 天，點兩下換照片", "6 back to the default pair")
    }

    /// #725-4 B′: expanded, the sheet, collapsed; then limited access with
    /// the notice above the card.
    func testComparisonScreens() {
        launchComparisonWall()
        let banner = comparisonOpen
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(banner.frame))
        XCTAssertTrue(cell(9).waitForExistence(timeout: 5))
        shot("comparison-expanded")

        comparisonOpen.tap()
        let preview = element("comparisonPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(element("comparisonExportButton").isHittable)
        XCTAssertTrue(element("comparisonCancelButton").isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(preview.frame))
        // The preview is composed off the main thread; wait for its spinner to go.
        XCTAssertTrue(app.activityIndicators["對比圖產生中"].waitForNonExistence(timeout: 10))
        shot("comparison-sheet")
        element("comparisonCancelButton").tap()
        XCTAssertTrue(element("comparisonSheet").waitForNonExistence(timeout: 5))

        let toggle = element("comparisonBannerToggle")
        XCTAssertEqual(toggle.label, "收合對比圖")
        toggle.tap()
        let expand = NSPredicate(format: "label == '展開對比圖'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expand, object: toggle)], timeout: 5),
                       .completed, "3")
        XCTAssertLessThanOrEqual(toggle.frame.height, 41, "collapsed to 40pt")
        shot("comparison-collapsed")
        toggle.tap()
        app.terminate()

        launchComparisonWall(arguments: ["-UITestPhotoAccess", "limited"])
        let notice = element("limitedAccessBanner")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(notice.frame.maxY, banner.frame.minY + 1, "4 the notice above the card")
        shot("comparison-limited")
    }

    // MARK: - #740 comparison export

    /// Waits for the preview to be composed and returns the two tiles' frames.
    private func comparisonTileFrames() -> (first: CGRect, second: CGRect) {
        XCTAssertTrue(element("comparisonLeftTile").waitForExistence(timeout: 5))
        XCTAssertTrue(app.activityIndicators["對比圖產生中"].waitForNonExistence(timeout: 10))
        return (element("comparisonLeftTile").frame, element("comparisonRightTile").frame)
    }

    /// #740-8, 9: the sheet has 隱藏文字 and 調整文字樣式 like the export panel;
    /// hiding turns the style link off; the style page opens, and a change there
    /// comes back to the sheet with the record's 疊字 off, so 顯示文字 is not tappable.
    func testComparisonTextOptionsAndStylePage() {
        launchComparisonWall()
        XCTAssertTrue(comparisonOpen.waitForExistence(timeout: 10))
        comparisonOpen.tap()
        let hide = element("comparisonHideTextButton")
        let style = element("comparisonStyleLink")
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "8")
        XCTAssertEqual(hide.label, "隱藏文字", "8")
        XCTAssertEqual(style.label, "調整文字樣式", "8")
        XCTAssertTrue(style.isEnabled)
        XCTAssertLessThan(hide.frame.midY, style.frame.midY)
        let sheet = element("comparisonSheet").frame
        for id in ["comparisonPreview", "comparisonHideTextButton", "comparisonStyleLink",
                   "comparisonExportButton", "comparisonCancelButton"] {
            XCTAssertTrue(sheet.contains(element(id).frame), "\(id) \(element(id).frame) in \(sheet)")
        }
        hide.tap()
        let shown = NSPredicate(format: "label == '顯示文字'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: hide)], timeout: 5),
                       .completed, "8")
        XCTAssertFalse(style.isEnabled, "8 the style page is off while the text is hidden")
        XCTAssertFalse(app.activityIndicators["對比圖產生中"].exists,
                       "the old preview stays up while the new one is made, no blank flash")
        XCTAssertTrue(element("comparisonPreview").exists)
        XCTAssertTrue(app.activityIndicators["對比圖產生中"].waitForNonExistence(timeout: 10))
        shot("comparison-hidden-text")
        hide.tap()
        let hiding = NSPredicate(format: "label == '隱藏文字'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hiding, object: hide)], timeout: 5),
                       .completed)

        style.tap()
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 5), "9")
        let toggle = app.switches["layerToggleOverlay"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        element("exportCloseButton").tap()
        XCTAssertTrue(element("comparisonSheet").waitForExistence(timeout: 5), "9 back on the sheet")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: hide)], timeout: 5),
                       .completed, "9 the record now hides the text")
        XCTAssertFalse(hide.isEnabled, "9")
    }

    /// #740-10: two landscape photos stack, and each half opens its own picker.
    func testComparisonStackedHalvesSwapSeparately() {
        launchComparisonWall(arguments: ["-UITestAspects", "1.3333"])
        XCTAssertTrue(comparisonOpen.waitForExistence(timeout: 10))
        comparisonOpen.tap()
        let frames = comparisonTileFrames()
        XCTAssertEqual(element("comparisonLeftTile").label, "上面照片，第 1 天，點兩下換照片", "10")
        XCTAssertEqual(element("comparisonRightTile").label, "下面照片，第 10 天，點兩下換照片", "10")
        XCTAssertLessThanOrEqual(frames.first.maxY, frames.second.minY + 1, "10 top over bottom")
        XCTAssertEqual(frames.first.minX, frames.second.minX, accuracy: 1)
        XCTAssertEqual(frames.first.width / frames.first.height, 4.0 / 3, accuracy: 0.05, "10")

        element("comparisonRightTile").tap()
        let picker = element("comparisonPicker")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "10")
        let fourth = picker.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'photoCell' AND label == '第 4 天'")).firstMatch
        XCTAssertTrue(fourth.waitForExistence(timeout: 5))
        fourth.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        let swapped = NSPredicate(format: "label == '下面照片，第 4 天，點兩下換照片'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: swapped,
                                                                      object: element("comparisonRightTile"))],
                                      timeout: 5), .completed, "10")
        XCTAssertEqual(element("comparisonLeftTile").label, "上面照片，第 1 天，點兩下換照片", "10 the top is unchanged")

        element("comparisonLeftTile").tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "10 the top half opens its own picker")
    }

    /// #740-12 B′: each layout's sheet, and the tile shapes it gives.
    func testComparisonLayoutScreens() {
        let cases: [(aspects: String, name: String, ratio: CGFloat, stacked: Bool)] = [
            ("0.75", "comparison-same-portrait", 0.75, false),
            ("0.75,0.5625", "comparison-portrait-cut", 0.75, false),
            ("1.3333,1.7778", "comparison-landscape-stacked", 4.0 / 3, true),
            ("0.75,1.3333", "comparison-mixed-square", 1, false)
        ]
        for (index, item) in cases.enumerated() {
            if index > 0 { app.terminate() }
            launchComparisonWall(arguments: ["-UITestAspects", item.aspects])
            XCTAssertTrue(comparisonOpen.waitForExistence(timeout: 10), item.name)
            comparisonOpen.tap()
            let frames = comparisonTileFrames()
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(window.contains(frames.first) && window.contains(frames.second), item.name)
            XCTAssertEqual(frames.first.width / frames.first.height, item.ratio, accuracy: 0.05, item.name)
            if item.stacked {
                XCTAssertLessThanOrEqual(frames.first.maxY, frames.second.minY + 1, item.name)
            } else {
                XCTAssertLessThanOrEqual(frames.first.maxX, frames.second.minX + 1, item.name)
            }
            XCTAssertTrue(element("comparisonExportButton").exists)
            sleep(1)
            shot(item.name)
        }
    }
}
