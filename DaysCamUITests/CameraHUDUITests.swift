import XCTest

/// #724: the camera's day HUD in the viewfinder's bottom-left corner
/// (acceptance 1, 6), no overlay, hint or style sheet (2; the missing 文字樣式
/// key is in `CameraUITests.test_712_1_layoutIsBackTo1x`), and a tap anywhere
/// on the viewfinder is focus (3). The HUD's place at each ratio is in
/// `CameraRatioUITests`. With `DAYSCAM_UI_SHOT_DIR`
/// in the test runner's environment the B′ screenshots (6) are also written
/// there for the PR.
final class CameraHUDUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Seeds one record 「我的相簿」 starting 2026-01-01, then launches on
    /// 2026-01-10 with the overlay and film date on, and opens its camera.
    private func launchCamera(extra: [String] = []) {
        let profiles = UUID().uuidString
        let seeding = XCUIApplication()
        seeding.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles]
        seeding.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-01"
        seeding.launch()
        XCTAssertTrue(seeding.openCamera())
        seeding.terminate()

        app = XCUIApplication()
        app.launchArguments += ["-UITestSkipOnboarding", "-UITestOpenFirstRecord", "-UITestFreshProfiles", profiles,
                                "-UITestRecordPhotos", "5", "-UITestBindAlbum", "-UITestFocus",
                                "-UITestFilmDate", "topLeading"] + extra
        app.launchEnvironment["DAYSCAM_FAKE_TODAY"] = "2026-01-10"
        app.launch()
        XCTAssertTrue(element("photoWall").waitForExistence(timeout: 10))
        XCTAssertTrue(app.openCamera())
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private var hud: XCUIElement { element("cameraDayHUD") }
    private var viewfinder: XCUIElement { element("cameraViewfinder") }
    private var ratioButton: XCUIElement { element("cameraRatioButton") }
    private var switcher: XCUIElement { element("cameraRecordSwitcher") }

    /// Takes a B′ screenshot, only when `DAYSCAM_UI_SHOT_DIR` asks for them.
    ///
    /// A screenshot is a by-product, not a check: on CI's runner the request
    /// once timed out after 58s with the camera preview live and failed a
    /// layout test whose assertions all held (#826), so a run that nobody
    /// reads screenshots from does not take any.
    private func shot(_ name: String) {
        guard let path = ProcessInfo.processInfo.environment["DAYSCAM_UI_SHOT_DIR"], !path.isEmpty else { return }
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("PR724_\(name)_\(device).png"))
    }

    private func assertOnScreen(_ item: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: 5), message, file: file, line: line)
        XCTAssertTrue(app.frame.contains(item.frame), "\(message): \(item.frame) in \(app.frame)", file: file, line: line)
    }

    /// Waits until the ratio key reads `label`.
    private func waitForRatio(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let reads = NSPredicate(format: "label == %@", "比例：\(label)")
        let expectation = XCTNSPredicateExpectation(predicate: reads, object: ratioButton)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed,
                       "ratio reads \(label), got \(ratioButton.label)", file: file, line: line)
    }

    /// The HUD sits 12pt in from the picture's bottom-left corner while the
    /// phone is held upright; where the picture runs behind the bottom bar
    /// (9:16) it sits 12pt above 「返回圖庫」 instead.
    private func assertHUDInBottomLeft(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let picture = viewfinder.frame
        let frame = hud.frame
        let thumbnail = element("cameraLatestThumbnail").frame
        XCTAssertTrue(picture.contains(frame), "\(message): \(frame) in \(picture)", file: file, line: line)
        XCTAssertEqual(frame.minX - picture.minX, 12, accuracy: 2, "\(message) 12pt from the left", file: file, line: line)
        let floor = min(picture.maxY, thumbnail.minY)
        XCTAssertEqual(floor - frame.maxY, 12, accuracy: 2, "\(message) 12pt above \(floor)", file: file, line: line)
        XCTAssertFalse(frame.intersects(thumbnail), "\(message) clear of 返回圖庫", file: file, line: line)
    }

    /// How long a wait may take. CI's runner is several times slower than a
    /// desk Mac (#758).
    private let patience: TimeInterval = 10

    /// One open quick-zoom preset, as read from a snapshot.
    private struct OpenPreset: Equatable {
        let identifier: String
        let frame: CGRect
    }

    /// Every quick-zoom preset on screen, from one snapshot of the app: all
    /// of them at the same moment, or none.
    private func zoomPresetsInOneSnapshot() -> [OpenPreset] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [OpenPreset] = []
        var pending: [XCUIElementSnapshot] = [root]
        while let next = pending.popLast() {
            if next.identifier.hasPrefix("zoomPreset-") {
                found.append(OpenPreset(identifier: next.identifier, frame: next.frame))
            }
            pending.append(contentsOf: next.children)
        }
        return found.sorted { $0.identifier < $1.identifier }
    }

    /// Opens the quick-zoom capsule and returns its presets once two
    /// snapshots in a row agree, which is when the opening animation is over.
    ///
    /// The capsule closes itself 3s after it opens (#302), so its presets
    /// cannot be read one query at a time: on a slow runner it is gone before
    /// the last one is asked for (#758). Each read here is one snapshot, and
    /// a capsule that closed in between is opened again.
    private func openZoomCapsule(_ message: String, file: StaticString = #filePath, line: UInt = #line) -> [OpenPreset] {
        let round = app.buttons["zoomRoundButton"]
        let two = app.buttons["zoomPreset-焦段 2 倍"]
        let deadline = Date().addingTimeInterval(45)
        var last: [OpenPreset] = []
        var opened = 0
        while Date() < deadline {
            let now = zoomPresetsInOneSnapshot()
            if now.count >= 2 {
                if now == last { return now }
                last = now
                continue
            }
            last = []
            if round.exists {
                round.tap()
                opened += 1
            }
            _ = two.waitForExistence(timeout: patience)
        }
        XCTFail("\(message): the capsule never stayed open long enough to read, opened \(opened) times",
                file: file, line: line)
        return []
    }

    /// Waits until the focus reticle is centred within 30pt of `point`, asking
    /// for its frame at least once however slow the runner is.
    private func waitForReticle(at point: CGPoint) -> (arrived: Bool, frame: CGRect) {
        let reticle = element("focusReticle")
        let deadline = Date().addingTimeInterval(patience)
        while true {
            let frame = reticle.exists ? reticle.frame : .null
            if abs(frame.midX - point.x) < 30 && abs(frame.midY - point.y) < 30 { return (true, frame) }
            if Date() >= deadline { return (false, frame) }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    // MARK: - 1: the HUD

    /// 1: 「第 10 天」 over today's date 「2026.01.10」 in the viewfinder's
    /// bottom-left corner, one VoiceOver element; no name, no overlay text,
    /// no film date.
    func test_724_1_hudShowsTheDayAndTheDate() {
        launchCamera()
        assertOnScreen(hud, "724-1 the HUD is drawn")
        XCTAssertEqual(hud.label, "第 10 天，2026.01.10", "724-1 the day over today's date, no name")
        assertHUDInBottomLeft("724-1")
        XCTAssertFalse(element("overlayText").exists, "724-1 no overlay text")
        XCTAssertFalse(element("overlayTextDraggable").exists, "724-1 no overlay text")
        XCTAssertFalse(element("filmDateStamp").exists, "724-1 no film date")
        XCTAssertFalse(element("overlayTip").exists, "724-2 no hint")
    }

    // MARK: - 3: focus everywhere

    /// 3: a tap is focus wherever it lands — on the HUD, where the overlay
    /// text used to be (bottom right) and in the middle — and opens nothing.
    func test_724_3_everyTapOnTheViewfinderFocuses() {
        launchCamera()
        assertOnScreen(hud, "the HUD is drawn")
        let reticle = element("focusReticle")
        let picture = viewfinder.frame
        let points: [(String, CGPoint)] = [
            ("the HUD", CGPoint(x: hud.frame.midX, y: hud.frame.midY)),
            ("the old text corner", CGPoint(x: picture.maxX - 60, y: picture.maxY - 40)),
            ("the middle", CGPoint(x: picture.midX, y: picture.midY)),
        ]
        for (name, point) in points {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            XCTAssertTrue(reticle.waitForExistence(timeout: patience), "724-3 \(name) focuses")
            let landed = waitForReticle(at: point)
            XCTAssertTrue(landed.arrived, "724-3 the reticle is at \(name): \(landed.frame) vs \(point)")
            XCTAssertFalse(element("stylePanel").exists, "724-3 \(name) opens no sheet")
        }
    }

    // MARK: - 6: the zoom control, and held sideways

    /// #724 review: the quick-zoom control sits in the picture's right half
    /// (bottom-right corner) and never overlaps the HUD, closed or open, at
    /// every ratio; at 9:16 it stays above the bottom bar so it still opens
    /// (#731). One screenshot of the open capsule per ratio.
    func test_724_6_hudClearsTheZoomControl() {
        launchCamera(extra: ["-UITestZoomPresets"])
        let round = app.buttons["zoomRoundButton"]
        let shutter = app.buttons["快門"]
        for (index, label) in ["3:4", "1:1", "9:16"].enumerated() {
            if index > 0 { ratioButton.tap() }
            waitForRatio(label)
            Thread.sleep(forTimeInterval: 1)
            let picture = viewfinder.frame
            assertOnScreen(hud, "\(label) the HUD is drawn")
            assertOnScreen(round, "\(label) the zoom control is drawn")
            XCTAssertGreaterThan(round.frame.minX, picture.midX, "\(label) zoom in the right half: \(round.frame)")
            XCTAssertLessThan(hud.frame.maxX, picture.midX, "\(label) HUD in the left half: \(hud.frame)")
            XCTAssertFalse(hud.frame.intersects(round.frame), "\(label) HUD \(hud.frame) clear of \(round.frame)")
            XCTAssertLessThan(round.frame.maxY, shutter.frame.minY, "\(label) zoom above the bottom row")

            let hudFrame = hud.frame
            let presets = openZoomCapsule("\(label) the capsule opens")
            shot("hud_\(label.replacingOccurrences(of: ":", with: "x"))_zoom_open")
            XCTAssertGreaterThanOrEqual(presets.count, 2, "\(label) the presets")
            for preset in presets {
                let frame = preset.frame
                XCTAssertGreaterThan(frame.minX, picture.midX, "\(label) open: \(preset.identifier) in the right half")
                XCTAssertTrue(picture.contains(frame), "\(label) open: \(preset.identifier) \(frame) in \(picture)")
                XCTAssertFalse(hudFrame.intersects(frame), "\(label) open: HUD clear of \(preset.identifier)")
            }
            // A tap on the picture closes the capsule (#541).
            viewfinder.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            XCTAssertTrue(round.waitForExistence(timeout: patience), "\(label) the capsule closes")
        }
    }

    /// #724 review: held sideways either way or upside down, the quick-zoom
    /// control turns with the picture into the held bottom-right corner,
    /// never overlaps the HUD, and its open capsule stays inside the picture;
    /// at 3:4 and 9:16 (upright is `test_724_6_hudClearsTheZoomControl`).
    /// One screenshot of the open capsule held sideways each way.
    func test_724_6_zoomControlAndHUDNeverShareACorner() {
        let cases: [(String, String)] = [("0", "landscape_top_left"), ("180", "landscape_top_right"),
                                         ("270", "upside_down")]
        for (angle, name) in cases {
            launchCamera(extra: ["-UITestZoomPresets", "-UITestCaptureRotationAngle", angle])
            let round = app.buttons["zoomRoundButton"]
            for (index, label) in ["3:4", "9:16"].enumerated() {
                if index > 0 {
                    ratioButton.tap()
                    waitForRatio("1:1")
                    ratioButton.tap()
                }
                waitForRatio(label)
                Thread.sleep(forTimeInterval: 1)
                let picture = viewfinder.frame
                assertOnScreen(hud, "\(name) \(label) the HUD is drawn")
                assertOnScreen(round, "\(name) \(label) the zoom control is drawn")
                XCTAssertTrue(picture.contains(round.frame), "\(name) \(label) zoom \(round.frame) in \(picture)")
                XCTAssertFalse(hud.frame.intersects(round.frame),
                               "\(name) \(label) HUD \(hud.frame) clear of zoom \(round.frame)")

                let hudFrame = hud.frame
                let presets = openZoomCapsule("\(name) \(label) the capsule opens")
                if label == "3:4" && name.hasPrefix("landscape") { shot("hud_3x4_zoom_open_\(name)") }
                XCTAssertGreaterThanOrEqual(presets.count, 2, "\(name) \(label) the presets")
                for preset in presets {
                    let frame = preset.frame
                    XCTAssertTrue(picture.contains(frame), "\(name) \(label) open: \(preset.identifier) \(frame) in \(picture)")
                    XCTAssertFalse(hudFrame.intersects(frame), "\(name) \(label) open: HUD clear of \(preset.identifier)")
                }
                viewfinder.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
                XCTAssertTrue(round.waitForExistence(timeout: patience), "\(name) \(label) the capsule closes")
            }
            app.terminate()
        }
    }

    /// 6: held sideways, the HUD turns with the picture (#571, #572): it
    /// stays inside the picture and is drawn on its own side, not upright.
    func test_724_6_hudTurnsWhenHeldSideways() {
        launchCamera(extra: ["-UITestCaptureRotationAngle", "0"])
        assertOnScreen(hud, "724-6 the HUD is drawn")
        let picture = viewfinder.frame
        XCTAssertTrue(picture.contains(hud.frame), "724-6 \(hud.frame) in \(picture)")
        XCTAssertGreaterThan(hud.frame.height, hud.frame.width, "724-6 the text runs along the long side")
        Thread.sleep(forTimeInterval: 1)
        shot("hud_landscape")
    }

    // MARK: - 733: SE's full-bleed 9:16 under the top bar

    /// #733: on SE the 9:16 picture runs behind the header, so held with the
    /// held bottom-left on the screen's top (top left, upside down) the HUD
    /// moves out from under the header bar and its toolbar buttons. One
    /// screenshot each way (B′).
    ///
    /// Skipped on taller phones: only SE's 9:16 picture reaches under the
    /// header, so elsewhere (CI's iPhone 17 Pro) every assertion holds by
    /// construction. Run it on an iPhone SE simulator when this layout changes;
    /// the layout numbers themselves are in `CameraScreenLayoutMetricsTests`.
    func test_733_1_hudClearsTheHeaderOnSE() throws {
        // `nativeBounds`, in pixels: the test runner has no launch screen, so
        // its `bounds` are the letterboxed 320×480 on every phone.
        try XCTSkipUnless(UIScreen.main.nativeBounds.height <= 1334, "#733 is about iPhone SE's 9:16 picture under the header")
        let cases: [(String, String)] = [("0", "landscape_top_left"), ("270", "upside_down")]
        for (angle, name) in cases {
            launchCamera(extra: ["-UITestCaptureRotationAngle", angle])
            ratioButton.tap()
            waitForRatio("1:1")
            ratioButton.tap()
            waitForRatio("9:16")
            Thread.sleep(forTimeInterval: 1)
            assertOnScreen(hud, "733-1 \(name) the HUD is drawn")
            let screen = app.windows.firstMatch.frame
            let headerBottom: CGFloat = 66
            let header = CGRect(x: 0, y: 0, width: screen.width, height: headerBottom)
            XCTAssertFalse(hud.frame.intersects(header), "733-1 \(name) HUD \(hud.frame) clear of header \(header)")
            XCTAssertFalse(hud.frame.intersects(ratioButton.frame), "733-1 \(name) clear of the ratio button")
            XCTAssertFalse(hud.frame.intersects(switcher.frame), "733-1 \(name) clear of the record switcher")
            XCTAssertTrue(viewfinder.frame.contains(hud.frame), "733-1 \(name) HUD in the picture")
            shot("hud_se_9x16_\(name)")
            app.terminate()
        }
    }
}
