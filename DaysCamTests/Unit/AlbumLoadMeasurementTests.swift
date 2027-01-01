import Photos
import XCTest
@testable import DaysCam

/// How long the synchronous, main-thread reads of a large album take (#811):
/// the wall's and the viewer's `reload()`, split into reading the photos,
/// building the sections and picking the comparison pair; the record list's counts; one `updateAndWait`.
/// Since #813 a mark is computed when its cell is first read, so only the
/// `…Reference` and `…FirstScreenMarks` tests include that cost.
/// Over a `FakeRecordAlbumLibrary`, so the library part is the fake's cost,
/// not PhotoKit's — `SystemAlbumLoadMeasurementTests` covers that.
///
/// No baselines or limits are stored. The `testMeasure…` tests run only with
/// `DAYSCAM_PERF=1` (`TEST_RUNNER_DAYSCAM_PERF=1 xcodebuild test …`, see
/// docs/WORKFLOW.md「效能量測」).
@MainActor
final class AlbumLoadMeasurementTests: XCTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private var defaults = UserDefaults.standard
    private var suiteName = ""
    private let calendar = DateFixture.taipei

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AlbumLoadMeasurementTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "AlbumLoadMeasurementTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: RecordSortMigration.doneKey)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    // MARK: - Fixtures

    private func today() throws -> Date {
        try XCTUnwrap(DateFixture.date(2026, 6, 30, hour: 12))
    }

    /// `count` photos, one per day up to a fixed today, all in one album.
    private func makeLibrary(count: Int) throws -> FakeRecordAlbumLibrary {
        let assets = FakeRecordAlbumLibrary.generatedPhotos(count: count, today: try today(), calendar: calendar)
        return FakeRecordAlbumLibrary(assets: assets,
                                      albums: [.init(id: "album", title: "小寶", assetIDs: assets.map(\.id))])
    }

    /// Starts before the oldest of 20,000 daily photos, so every mark takes
    /// the full rendering path rather than the short "前 N 天" one.
    private func makeProfile(units: Set<DisplayUnit> = [.month, .day]) -> CameraProfile {
        CameraProfile(name: "小寶", startDate: DateFixture.components(1970, 1, 1),
                      displayUnits: units, albumIdentifier: "album")
    }

    private func makeStore(seedsFreshInstall: Bool = true) throws -> ProfileStore {
        let now = try today()
        let store = ProfileStore(directory: directory, calendar: calendar, now: { now },
                                 defaults: defaults, scheduler: ProfileStore.immediateScheduler,
                                 seedsFreshInstall: seedsFreshInstall)
        store.load()
        return store
    }

    // MARK: - Measuring

    private func skipUnlessMeasuring() throws {
        try XCTSkipUnless(PerformanceMeasurement.isEnabled, PerformanceMeasurement.skipMessage)
    }

    private func measureWallReload(count: Int) throws {
        try skipUnlessMeasuring()
        let store = try makeStore()
        let profile = try store.add(makeProfile())
        let model = PhotoWallModel(profileID: profile.id, store: store, library: try makeLibrary(count: count),
                                   calendar: calendar, todayText: { _ in "" }, defaults: defaults)
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            model.reload()
        }
        XCTAssertEqual(model.photoIDs.count, count)
        XCTAssertEqual(model.sections.reduce(0) { $0 + $1.cells.count }, count)
    }

    private func measureDetailReload(count: Int) throws {
        try skipUnlessMeasuring()
        let store = try makeStore()
        let profile = try store.add(makeProfile())
        // Opened on the newest photo, as from the bottom of the wall: the
        // worst case for finding the selection again.
        let model = PhotoDetailModel(profileID: profile.id, startingAt: "uitest-photo-\(count)", store: store,
                                     library: try makeLibrary(count: count), calendar: calendar)
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            model.reload()
        }
        XCTAssertEqual(model.photos.count, count)
    }

    private func measureLibraryPhotos(count: Int) throws {
        try skipUnlessMeasuring()
        let library = try makeLibrary(count: count)
        var read = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            read = library.photos(albumIdentifier: "album", fallbackIDs: []).count
        }
        XCTAssertEqual(read, count)
    }

    private func measureSections(count: Int, units: Set<DisplayUnit> = [.month, .day]) throws {
        try skipUnlessMeasuring()
        let photos = try makeLibrary(count: count).photos(albumIdentifier: "album", fallbackIDs: [])
        let profile = makeProfile(units: units)
        let calendar = calendar
        var cells = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            cells = PhotoWallModel.sections(for: photos, profile: profile, calendar: calendar)
                .reduce(0) { $0 + $1.cells.count }
        }
        XCTAssertEqual(cells, count)
    }

    private func measureComparisonPair(count: Int, reference: Bool = false) throws {
        try skipUnlessMeasuring()
        let candidates = try makeLibrary(count: count).photos(albumIdentifier: "album", fallbackIDs: [])
            .compactMap { photo in
                photo.creationDate.map { ComparisonPicker.Candidate(id: photo.id, creationDate: $0) }
            }
        let profile = makeProfile()
        let calendar = calendar
        var found = false
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            found = reference
                ? DayMarkReference.defaultPair(candidates, profile: profile, calendar: calendar) != nil
                : ComparisonPicker.defaultPair(candidates, profile: profile, calendar: calendar) != nil
        }
        XCTAssertEqual(candidates.count, count)
        XCTAssertTrue(found)
    }

    /// `count` photos, `perDay` on each day, oldest first: what sharing a
    /// day's mark saves on an album that is not one photo a day (#813).
    private func severalADay(count: Int, perDay: Int) throws -> [RecordPhoto] {
        let days = try makeLibrary(count: count / perDay).photos(albumIdentifier: "album", fallbackIDs: [])
        return days.flatMap { day in
            (0..<perDay).map { RecordPhoto(id: "\(day.id)-\($0)", creationDate: day.creationDate?.addingTimeInterval(TimeInterval($0) * 600)) }
        }
    }

    /// The marks as they were computed before #813 (`DayMarkReference`), for
    /// a before/after within one run.
    private func measureReferenceSections(_ photos: [RecordPhoto]) throws {
        try skipUnlessMeasuring()
        let profile = makeProfile()
        let calendar = calendar
        var cells = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            cells = DayMarkReference.sections(for: photos, profile: profile, calendar: calendar)
                .reduce(0) { $0 + $1.marks.count }
        }
        XCTAssertEqual(cells, photos.count)
    }

    private func measureSections(_ photos: [RecordPhoto]) throws {
        try skipUnlessMeasuring()
        let profile = makeProfile()
        let calendar = calendar
        var cells = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            cells = PhotoWallModel.sections(for: photos, profile: profile, calendar: calendar)
                .reduce(0) { $0 + $1.cells.count }
        }
        XCTAssertEqual(cells, photos.count)
    }

    // MARK: - Not skipped

    /// The fixture measures the expensive path: no photo is before the start
    /// date, and the wall reads the album once per `reload()`.
    func testFixtureMarksEveryPhotoFromTheStartDate() throws {
        let store = try makeStore()
        let profile = try store.add(makeProfile())
        let library = try makeLibrary(count: 20_000)
        let photos = library.photos(albumIdentifier: "album", fallbackIDs: [])
        let oldest = try XCTUnwrap(photos.first)
        XCTAssertFalse(PhotoWallModel.dayMarkTexts(creationDate: oldest.creationDate, profile: profile,
                                                   calendar: calendar).isBeforeStart)
        let small = try makeLibrary(count: 10)
        let model = PhotoWallModel(profileID: profile.id, store: store, library: small,
                                   calendar: calendar, todayText: { _ in "" }, defaults: defaults)
        let before = small.photosCalls
        model.reload()
        XCTAssertEqual(small.photosCalls - before, 1)
        XCTAssertEqual(model.photoIDs.count, 10)
    }

    // MARK: - Wall reload()

    func testMeasureWallReload1000() throws { try measureWallReload(count: 1000) }
    func testMeasureWallReload5000() throws { try measureWallReload(count: 5000) }
    func testMeasureWallReload20000() throws { try measureWallReload(count: 20_000) }

    // MARK: - Viewer reload()

    func testMeasureDetailReload1000() throws { try measureDetailReload(count: 1000) }
    func testMeasureDetailReload5000() throws { try measureDetailReload(count: 5000) }
    func testMeasureDetailReload20000() throws { try measureDetailReload(count: 20_000) }

    // MARK: - Split: reading the (fake) library

    func testMeasureLibraryPhotos1000() throws { try measureLibraryPhotos(count: 1000) }
    func testMeasureLibraryPhotos5000() throws { try measureLibraryPhotos(count: 5000) }
    func testMeasureLibraryPhotos20000() throws { try measureLibraryPhotos(count: 20_000) }

    // MARK: - Split: building the wall's sections

    // Until #813 this computed every photo's mark (the `…Reference` tests
    // below still do); now it only files the photos by month.

    func testMeasureSections1000() throws { try measureSections(count: 1000) }
    func testMeasureSections5000() throws { try measureSections(count: 5000) }
    func testMeasureSections20000() throws { try measureSections(count: 20_000) }

    /// The cheapest and the dearest unit choices, to bound the above.
    func testMeasureSections20000DayOnly() throws { try measureSections(count: 20_000, units: [.day]) }
    func testMeasureSections20000AllUnits() throws {
        try measureSections(count: 20_000, units: Set(DisplayUnit.allCases))
    }

    // MARK: - #813: the marks a screen reads

    /// Since #813 `sections` computes no mark; a cell's texts are computed
    /// when it is first read. This is one wall of 5,000 built and the newest
    /// 30 cells (ten rows) read, a first screen's worth, each its own day.
    func testMeasureSections5000AndFirstScreenMarks() throws {
        try skipUnlessMeasuring()
        let photos = try makeLibrary(count: 5000).photos(albumIdentifier: "album", fallbackIDs: [])
        let profile = makeProfile()
        let calendar = calendar
        var texts = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            let cells = PhotoWallModel.sections(for: photos, profile: profile, calendar: calendar).flatMap(\.cells)
            texts = cells.suffix(30).reduce(0) { $0 + $1.dayTexts.count + ($1.isBeforeStart ? 1 : 0) }
        }
        // One or two texts a cell: "N 個月又 M 天" then "N 個月", the same
        // text twice being kept once.
        XCTAssertGreaterThan(texts, 30)
        XCTAssertLessThanOrEqual(texts, 60)
    }

    // MARK: - #813: before and after in one run

    /// `testMeasureSections5000` as it was before #813.
    func testMeasureSections5000Reference() throws {
        try measureReferenceSections(try makeLibrary(count: 5000).photos(albumIdentifier: "album", fallbackIDs: []))
    }

    /// 5,000 photos, ten on each of 500 days.
    func testMeasureSections5000TenADay() throws { try measureSections(try severalADay(count: 5000, perDay: 10)) }
    func testMeasureSections5000TenADayReference() throws {
        try measureReferenceSections(try severalADay(count: 5000, perDay: 10))
    }

    /// `testMeasureComparisonPair5000` as it was before #813.
    func testMeasureComparisonPair5000Reference() throws { try measureComparisonPair(count: 5000, reference: true) }

    // MARK: - Split: picking the comparison card's pair

    func testMeasureComparisonPair1000() throws { try measureComparisonPair(count: 1000) }
    func testMeasureComparisonPair5000() throws { try measureComparisonPair(count: 5000) }
    func testMeasureComparisonPair20000() throws { try measureComparisonPair(count: 20_000) }

    // MARK: - Record list

    /// 20 records, each bound to its own album of 1,000 photos: one
    /// `reloadLibrary()` and the rows it makes the list re-read.
    func testMeasureRecordListReloadWith20Albums() throws {
        try skipUnlessMeasuring()
        let perAlbum = 1000
        let assets = FakeRecordAlbumLibrary.generatedPhotos(count: perAlbum * ProfileStore.profileLimit,
                                                            today: try today(), calendar: calendar)
        let albums = (0..<ProfileStore.profileLimit).map { index in
            FakeRecordAlbumLibrary.Album(id: "album-\(index)", title: "紀錄 \(index)",
                                         assetIDs: assets[(index * perAlbum)..<((index + 1) * perAlbum)].map(\.id))
        }
        let library = FakeRecordAlbumLibrary(assets: assets, albums: albums)
        let store = try makeStore(seedsFreshInstall: false)
        for album in albums {
            try store.add(CameraProfile(name: album.title, startDate: DateFixture.components(2020, 1, 1),
                                        albumIdentifier: album.id))
        }
        let now = try today()
        let model = RecordListModel(store: store, library: library, defaults: defaults, calendar: calendar,
                                    calculator: DayCountCalculator(calendar: calendar, now: { now }))
        var rows: [RecordListModel.Row] = []
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            model.reloadLibrary()
            rows = model.rows
        }
        XCTAssertEqual(rows.count, ProfileStore.profileLimit)
        XCTAssertTrue(rows.allSatisfy { $0.subtitle.hasSuffix("\(perAlbum) 張") }, "\(rows.map(\.subtitle))")
    }

    // MARK: - Synchronous profile write

    /// One `updateAndWait` with 20 records holding 500 fallback ids each,
    /// the write behind adding or removing a photo under limited access.
    func testMeasureUpdateAndWait() throws {
        try skipUnlessMeasuring()
        let store = try makeStore(seedsFreshInstall: false)
        func fallbackIDs(_ record: Int) -> [String] {
            // The shape of a `PHAsset.localIdentifier`.
            (0..<500).map { String(format: "%08X-0000-4000-8000-%012X/L0/001", record, $0) }
        }
        var profiles: [CameraProfile] = []
        for index in 0..<ProfileStore.profileLimit {
            profiles.append(try store.add(CameraProfile(name: "紀錄 \(index)",
                                                        startDate: DateFixture.components(2020, 1, 1),
                                                        fallbackAssetIDs: fallbackIDs(index))))
        }
        var current = try XCTUnwrap(profiles.first)
        var writes = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            // Drop one id, then put it back: a real change every time.
            if current.fallbackAssetIDs.count == 500 {
                current.fallbackAssetIDs.removeLast()
            } else {
                current.fallbackAssetIDs = fallbackIDs(0)
            }
            if let stored = try? store.updateAndWait(current) {
                current = stored
                writes += 1
            }
        }
        XCTAssertEqual(writes, PerformanceMeasurement.options.iterationCount + 1)
        let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.size] as? Int)
        XCTAssertGreaterThan(size, 20 * 500 * 40, "profiles.json is \(size) bytes")
    }
}

/// Shared switches of the #811 measurements.
enum PerformanceMeasurement {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["DAYSCAM_PERF"] == "1" }
    static let skipMessage = "Set TEST_RUNNER_DAYSCAM_PERF=1 to measure."

    /// Ten measured runs after XCTest's own discarded first one.
    static var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 10
        return options
    }
}
