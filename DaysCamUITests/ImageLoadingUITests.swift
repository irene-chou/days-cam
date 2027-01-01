import XCTest

/// #810 acceptance 3–6 and 8: what the viewer, the export sheet's preview and
/// the 文字樣式 preview show while their photo loads and when it cannot load.
/// The fake library's `-UITestImageDelay`, `-UITestImageLowResFirst` and
/// `-UITestImageFailure` hold, stage and fail the read. With
/// `DAYSCAM_UI_SHOT_DIR` in the test runner's environment the B′ screenshots
/// are also written there.
final class ImageLoadingUITests: XCTestCase {
    /// Seconds the fake holds an image back: long enough for a slow
    /// simulator to find the spinner and take its screenshot.
    private static let delay = "5"
    private static let failedMessage = "無法載入照片"

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Seeds one record starting 2026-01-01, then launches on 2026-01-10 with
    /// five photos, one per day ending that day, and opens the record.
    private func launchWall(arguments: [String]) {
        let profiles = UUID().uuidString
        let seeding = XCUIApplication()
        seeding.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles]
        seeding.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-01"
        seeding.launch()
        XCTAssertTrue(seeding.openCamera())
        seeding.terminate()

        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles,
                                "-UITestRecordPhotos", "5", "-UITestBindAlbum", "-UITestMixedAspects"] + arguments
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func cell(_ index: Int) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "photoCell").element(boundBy: index)
    }

    private func openViewer(cell index: Int) {
        XCTAssertTrue(cell(index).waitForExistence(timeout: 10))
        cell(index).tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5))
    }

    /// Ticks every photo and presses 匯出.
    private func openBatchPreview() {
        XCTAssertTrue(element("wallSelectButton").waitForExistence(timeout: 10))
        XCTAssertTrue(cell(0).waitForExistence(timeout: 5))
        element("wallSelectButton").tap()
        XCTAssertTrue(element("wallSelectAllButton").waitForExistence(timeout: 5))
        element("wallSelectAllButton").tap()
        element("wallExportButton").tap()
        XCTAssertTrue(element("batchExportSheet").waitForExistence(timeout: 5))
    }

    private func waitForTitle(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = element("photoDetailTitle")
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: title)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed,
                       "title was \(title.label)", file: file, line: line)
    }

    private func waitUntilGone(_ item: XCUIElement, timeout: TimeInterval = 15, _ message: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: timeout), .completed, message, file: file, line: line)
    }

    /// Asserts `item` is wholly on screen and inside `container`, then takes
    /// the screenshot: what the picture is for must be in it.
    private func shot(_ name: String, showing item: XCUIElement, in container: XCUIElement,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.exists, "\(name): \(item) is up", file: file, line: line)
        XCTAssertTrue(app.frame.contains(item.frame), "\(name): \(item.frame) on screen", file: file, line: line)
        XCTAssertTrue(container.frame.insetBy(dx: -1, dy: -1).contains(item.frame),
                      "\(name): \(item.frame) inside \(container.frame)", file: file, line: line)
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

    // MARK: - Viewer (3, 4, 5)

    /// 3, 8: while the photo is held back the page shows the spinner, in
    /// the middle of the page, and no image; the image then replaces it.
    func test_810_3_viewerShowsTheSpinnerUntilThePhotoLoads() {
        launchWall(arguments: ["-UITestImageDelay", Self.delay])
        openViewer(cell: 4)
        let loading = element("photoDetailLoading")
        XCTAssertTrue(loading.waitForExistence(timeout: 4), "3 the spinner shows while the photo loads")
        XCTAssertFalse(element("photoDetailImage").exists, "3 no image yet")
        XCTAssertFalse(element("photoDetailLoadFailed").exists)
        let page = element("photoDetail").frame
        XCTAssertEqual(loading.frame.midX, page.midX, accuracy: 2, "3 centered")
        shot("viewer-loading", showing: loading, in: element("photoDetail"))

        XCTAssertTrue(element("photoDetailImage").waitForExistence(timeout: 15), "3 the photo arrives")
        waitUntilGone(loading, "3 the spinner goes once the photo is up")
        XCTAssertFalse(element("photoDetailLoadFailed").exists)
    }

    /// 4: with a low-resolution image first, the page shows it at once, says
    /// so in the image's value, and never shows the spinner; the final image
    /// then takes its place, in the same frame, and the value clears.
    func test_810_4_lowResolutionImageShowsFirstWithoutTheSpinner() {
        launchWall(arguments: ["-UITestImageDelay", Self.delay, "-UITestImageLowResFirst"])
        openViewer(cell: 4)
        let image = element("photoDetailImage")
        XCTAssertTrue(image.waitForExistence(timeout: 4), "4 an image is up before the final one")
        XCTAssertEqual(image.value as? String, "低解析度預覽", "4 it is the low-resolution one")
        let lowFrame = image.frame
        XCTAssertTrue(lowFrame.height > lowFrame.width, "the newest photo is portrait")
        let loading = element("photoDetailLoading")
        // Well past the 0.3 seconds a spinner would take, still before the final image.
        for _ in 0..<4 {
            XCTAssertFalse(loading.exists, "4 no spinner over the low-resolution image")
            Thread.sleep(forTimeInterval: 0.4)
        }

        let final = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "NOT (value CONTAINS %@)", "低解析度預覽"), object: image)
        XCTAssertEqual(XCTWaiter().wait(for: [final], timeout: 15), .completed, "4 the final image, value \(String(describing: image.value))")
        XCTAssertFalse(loading.exists, "4 no spinner at the end either")
        XCTAssertFalse(element("photoDetailLoadFailed").exists)
        XCTAssertEqual(image.frame.width, lowFrame.width, accuracy: 2, "4 the final image sits where the first did")
        XCTAssertEqual(image.frame.height, lowFrame.height, accuracy: 2)
        XCTAssertEqual(image.frame.midY, lowFrame.midY, accuracy: 2)
    }

    /// 5, 8: a photo that cannot load shows 無法載入照片 instead of a blank
    /// page, and the pages still turn both ways.
    func test_810_5_failedPhotoShowsTheMessageAndPagesStillTurn() {
        launchWall(arguments: ["-UITestImageFailure"])
        openViewer(cell: 0)
        waitForTitle(containing: "第 6 天")
        let failed = element("photoDetailLoadFailed")
        XCTAssertTrue(failed.waitForExistence(timeout: 5), "5 the failure shows")
        XCTAssertEqual(failed.label, Self.failedMessage, "5")
        XCTAssertFalse(element("photoDetailImage").exists)
        XCTAssertFalse(element("photoDetailLoading").exists, "5 not left spinning")
        shot("viewer-failed", showing: failed, in: element("photoDetail"))

        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 7 天")
        XCTAssertTrue(element("photoDetailLoadFailed").waitForExistence(timeout: 5), "5 the next page says so too")
        element("photoDetail").swipeLeft()
        waitForTitle(containing: "第 8 天")
        element("photoDetail").swipeRight()
        waitForTitle(containing: "第 7 天")
        XCTAssertTrue(element("photoDetailExportButton").exists, "the bottom bar is still there")
    }

    // MARK: - Export sheet preview (6)

    /// 6, 8: the carousel shows its spinner while the photo is held back;
    /// 匯出 can be pressed meanwhile; the image then replaces the spinner.
    func test_810_6_batchPreviewShowsTheSpinnerUntilThePhotoLoads() {
        launchWall(arguments: ["-UITestImageDelay", Self.delay])
        openBatchPreview()
        let loading = element("batchExportPreviewLoading")
        XCTAssertTrue(loading.waitForExistence(timeout: 4), "6 the spinner shows while the preview loads")
        XCTAssertFalse(element("batchExportPreviewLoadFailed").exists)
        XCTAssertTrue(element("batchExportStartButton").exists, "6 匯出 is there while the preview loads")
        shot("batch-preview-loading", showing: loading, in: element("batchExportPreview"))
        waitUntilGone(loading, "6 the spinner goes once the preview is up")
        XCTAssertFalse(element("batchExportPreviewLoadFailed").exists)
    }

    /// 6, 8: a preview that cannot load shows 無法載入照片, on the next
    /// photo too; 匯出 still starts the export, which reads the originals.
    func test_810_6_batchPreviewFailureShowsTheMessageAndExportStillRuns() {
        launchWall(arguments: ["-UITestImageFailure", "-UITestExportDelay", "2.5"])
        openBatchPreview()
        let failed = element("batchExportPreviewLoadFailed")
        XCTAssertTrue(failed.waitForExistence(timeout: 5), "6 the failure shows")
        XCTAssertEqual(failed.label, Self.failedMessage, "6")
        XCTAssertFalse(element("batchExportPreviewLoading").exists, "6 not left spinning")
        shot("batch-preview-failed", showing: failed, in: element("batchExportPreview"))

        element("batchExportNext").tap()
        XCTAssertTrue(element("batchExportPreviewLoadFailed").waitForExistence(timeout: 5), "6 the next photo says so too")
        element("batchExportStartButton").tap()
        XCTAssertTrue(element("batchExportProgressTitle").waitForExistence(timeout: 5),
                      "6 匯出 runs though the preview failed")
    }

    // MARK: - 文字樣式 preview (6)

    /// 6, 8: the 文字樣式 preview shows its spinner while the photo is held
    /// back, then the photo.
    func test_810_6_stylePreviewShowsTheSpinnerUntilThePhotoLoads() {
        launchWall(arguments: ["-UITestImageDelay", Self.delay, "-UITestOpenExport"])
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 10), "-UITestOpenExport opened the page")
        let loading = element("exportPreviewLoading")
        XCTAssertTrue(loading.waitForExistence(timeout: 4), "6 the spinner shows while the preview loads")
        XCTAssertFalse(element("exportPreviewLoadFailed").exists)
        shot("style-preview-loading", showing: loading, in: element("exportPreview"))
        waitUntilGone(loading, "6 the spinner goes once the preview is up")
        XCTAssertFalse(element("exportPreviewLoadFailed").exists)
        XCTAssertTrue(element("exportCloseButton").exists)
    }

    /// 6, 8: a 文字樣式 preview that cannot load shows 無法載入照片; the
    /// page still closes.
    func test_810_6_stylePreviewFailureShowsTheMessage() {
        launchWall(arguments: ["-UITestImageFailure", "-UITestOpenExport"])
        XCTAssertTrue(element("exportView").waitForExistence(timeout: 10), "-UITestOpenExport opened the page")
        let failed = element("exportPreviewLoadFailed")
        XCTAssertTrue(failed.waitForExistence(timeout: 5), "6 the failure shows")
        XCTAssertEqual(failed.label, Self.failedMessage, "6")
        XCTAssertFalse(element("exportPreviewLoading").exists, "6 not left spinning")
        shot("style-preview-failed", showing: failed, in: element("exportPreview"))
        element("exportCloseButton").tap()
        XCTAssertTrue(element("photoDetail").waitForExistence(timeout: 5), "back on the viewer")
        XCTAssertTrue(element("photoDetailLoadFailed").waitForExistence(timeout: 5), "which says so too")
    }
}
