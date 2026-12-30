import Combine
import UIKit
import XCTest
@testable import DaysCam

/// Baseline timings of browsing 2,000 photos (#773), for comparing before and
/// after on the same simulator. No baselines or limits are stored.
///
/// The `testMeasure…` tests run only with `DAYSCAM_PERF=1`
/// (`TEST_RUNNER_DAYSCAM_PERF=1 xcodebuild test …`).
@MainActor
final class BrowsePerformanceBaselineTests: XCTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private var defaults = UserDefaults.standard
    private var suiteName = ""
    private let calendar = DateFixture.taipei
    private static let photoCount = 2000

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BrowsePerformanceBaselineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "BrowsePerformanceBaselineTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    private func skipUnlessMeasuring() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DAYSCAM_PERF"] == "1",
                          "Set TEST_RUNNER_DAYSCAM_PERF=1 to measure.")
    }

    private var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        return options
    }

    /// 2,000 photos, one per day up to a fixed today, all in one album.
    private func makeLibrary() throws -> FakeRecordAlbumLibrary {
        let today = try XCTUnwrap(DateFixture.date(2026, 6, 30, hour: 12))
        let assets = FakeRecordAlbumLibrary.generatedPhotos(count: Self.photoCount, today: today, calendar: calendar)
        return FakeRecordAlbumLibrary(assets: assets,
                                      albums: [.init(id: "album", title: "小寶", assetIDs: assets.map(\.id))])
    }

    private func makeProfile() -> CameraProfile {
        CameraProfile(name: "小寶", startDate: DateFixture.components(2020, 1, 1),
                      displayUnits: [.month, .day], albumIdentifier: "album")
    }

    private func makeStore() throws -> (ProfileStore, CameraProfile) {
        let now = try XCTUnwrap(DateFixture.date(2026, 6, 30, hour: 12))
        let store = ProfileStore(directory: directory, calendar: calendar, now: { now },
                                 defaults: defaults, scheduler: ProfileStore.immediateScheduler)
        store.load()
        return (store, try store.add(makeProfile()))
    }

    private func makeWall(store: ProfileStore, profile: CameraProfile,
                          library: FakeRecordAlbumLibrary) -> PhotoWallModel {
        PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                       todayText: { _ in "" }, defaults: defaults)
    }

    /// Not skipped: the wall reads the library when it opens. The exact count
    /// is left to the cards that reduce it.
    func testOpeningTheWallCallCountsAreRecorded() async throws {
        let (store, profile) = try makeStore()
        let library = try makeLibrary()
        let model = makeWall(store: store, profile: profile, library: library)
        await model.prepare()
        model.reload()
        XCTAssertEqual(model.photoIDs.count, Self.photoCount)
        XCTAssertGreaterThanOrEqual(library.photosCalls, 1)
    }

    func testMeasureOpeningTheWall() throws {
        try skipUnlessMeasuring()
        let (store, profile) = try makeStore()
        let library = try makeLibrary()
        var count = 0
        measure(metrics: [XCTClockMetric()], options: options) {
            let model = makeWall(store: store, profile: profile, library: library)
            model.reload()
            count = model.photoIDs.count
        }
        XCTAssertEqual(count, Self.photoCount)
    }

    func testMeasureRemarkingTheWall() throws {
        try skipUnlessMeasuring()
        let (store, profile) = try makeStore()
        let model = makeWall(store: store, profile: profile, library: try makeLibrary())
        var current = profile
        var toggles = 0
        var remarks = 0
        // 月＋天 reads the same under both rules, so count the re-marks
        // rather than compare texts.
        let subscription = model.$sections.dropFirst().sink { _ in remarks += 1 }
        defer { subscription.cancel() }
        func toggleCountingRule() {
            current.countingRule = current.countingRule == .dayOne ? .dayZero : .dayOne
            XCTAssertNoThrow(try store.update(current))
            toggles += 1
        }
        measure(metrics: [XCTClockMetric()], options: options) {
            toggleCountingRule()
        }
        XCTAssertGreaterThan(toggles, 0)
        XCTAssertEqual(remarks, toggles)
    }

    func testMeasureComparisonPickerSections() throws {
        try skipUnlessMeasuring()
        let library = try makeLibrary()
        let photos = library.photos(albumIdentifier: "album", fallbackIDs: [])
        let model = ComparisonModel(profile: makeProfile(), photos: photos,
                                    leftID: "uitest-photo-1", rightID: "uitest-photo-\(Self.photoCount)",
                                    library: library, calendar: calendar,
                                    resolveFont: { _ in .pingFang },
                                    save: { _, completion in completion(.success("new")) })
        var count = 0
        measure(metrics: [XCTClockMetric()], options: options) {
            for _ in 0..<10 {
                count = model.pickerSections.reduce(0) { $0 + $1.cells.count }
            }
        }
        XCTAssertEqual(count, Self.photoCount)
    }

    func testMeasureComparisonCompose() throws {
        try skipUnlessMeasuring()
        let size = CGSize(width: 4032, height: 3024)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        func solid(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: size, format: format).image { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
        }
        let left = ComparisonRenderer.Tile(image: solid(.darkGray), text: "第 1 天", filmDate: nil)
        let right = ComparisonRenderer.Tile(image: solid(.lightGray), text: "第 2000 天", filmDate: nil)
        var composed: UIImage?
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()], options: options) {
            autoreleasepool {
                composed = ComparisonRenderer().compose(left: left, right: right, style: OverlayStyle(),
                                                        placement: .default, font: .pingFang,
                                                        maxSide: ComparisonLayout.exportMaxSide,
                                                        focus: { _ in nil })
            }
        }
        XCTAssertNotNil(composed)
    }
}
