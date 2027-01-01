import Photos
import XCTest
@testable import DaysCam

/// How long the real PhotoKit reads take on a simulator filled with
/// `xcrun simctl addmedia` (#811): every still photo of the library is put in
/// one album named `perf811-<count>`, then `SystemRecordAlbumLibrary` and a
/// wall over it are measured.
///
/// Runs only with `DAYSCAM_PERF=1` **and** photo access already granted
/// (`xcrun simctl privacy <device> grant photos com.irenechou.DaysCam`); it
/// never asks. `DAYSCAM_PERF_EXPECTED_PHOTOS=<n>` makes it fail unless the
/// library holds exactly `n` photos. Use a throwaway simulator: the album it
/// creates stays. See docs/WORKFLOW.md「效能量測」.
@MainActor
final class SystemAlbumLoadMeasurementTests: XCTestCase {
    private struct Fixture {
        let albumID: String
        /// Every still photo's id, in the library's own order.
        let ids: [String]
    }

    /// How many fallback ids the limited-access measurements carry.
    private static let fallbackCount = 500
    private static var cached: Fixture?

    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private var defaults = UserDefaults.standard
    private var suiteName = ""
    private let library = SystemRecordAlbumLibrary()

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("SystemAlbumLoadMeasurementTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "SystemAlbumLoadMeasurementTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    /// Skips unless measuring on a simulator with access and photos; returns
    /// the album holding every photo, creating it on first use.
    private func fixture() async throws -> Fixture {
        try XCTSkipUnless(PerformanceMeasurement.isEnabled, PerformanceMeasurement.skipMessage)
        let status = library.authorizationStatus()
        try XCTSkipUnless(status == .authorized,
                          "Photo access is \(status.rawValue), not full: grant it with simctl first; this test never asks.")
        if let cached = Self.cached { return cached }
        var ids: [String] = []
        PHAsset.fetchAssets(with: .image, options: nil).enumerateObjects { asset, _, _ in
            ids.append(asset.localIdentifier)
        }
        try XCTSkipIf(ids.isEmpty, "The library has no photos: fill it with simctl addmedia.")
        if let expected = ProcessInfo.processInfo.environment["DAYSCAM_PERF_EXPECTED_PHOTOS"].flatMap(Int.init) {
            XCTAssertEqual(ids.count, expected, "photos in the simulator's library")
        }
        let title = "perf811-\(ids.count)"
        var albumID: String?
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { collection, _, stop in
                if collection.localizedTitle == title {
                    albumID = collection.localIdentifier
                    stop.pointee = true
                }
            }
        let fixture: Fixture
        if let albumID {
            fixture = Fixture(albumID: albumID, ids: ids)
        } else {
            fixture = Fixture(albumID: try await library.addAssets(ids, albumIdentifier: nil, albumTitle: title),
                              ids: ids)
        }
        XCTAssertEqual(library.photoCount(albumIdentifier: fixture.albumID, fallbackIDs: []), ids.count)
        let months = Set(library.photos(albumIdentifier: fixture.albumID, fallbackIDs: []).compactMap { photo in
            photo.creationDate.map { Calendar.current.dateComponents([.year, .month], from: $0) }
        }).count
        print("PERF811 photos=\(ids.count) months=\(months) album=\(title)")
        Self.cached = fixture
        return fixture
    }

    private var fallbackIDs: [String] {
        Array((Self.cached?.ids ?? []).prefix(Self.fallbackCount))
    }

    private func makeStore() -> ProfileStore {
        let store = ProfileStore(directory: directory, defaults: defaults,
                                 scheduler: ProfileStore.immediateScheduler, seedsFreshInstall: false)
        store.load()
        return store
    }

    // MARK: - Enumerating

    /// `photos` of the album: the fetch plus one `RecordPhoto` per asset.
    func testMeasureAlbumPhotos() async throws {
        let fixture = try await fixture()
        var read = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            read = library.photos(albumIdentifier: fixture.albumID, fallbackIDs: []).count
        }
        XCTAssertEqual(read, fixture.ids.count)
    }

    /// `photos` by id alone, as under limited access: 500 fallback ids.
    func testMeasureFallbackPhotos500() async throws {
        let fixture = try await fixture()
        let ids = fallbackIDs
        var read = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            read = library.photos(albumIdentifier: nil, fallbackIDs: ids).count
        }
        XCTAssertEqual(read, min(Self.fallbackCount, fixture.ids.count))
    }

    /// The album's ids, which the wall also reads when the record has
    /// fallback ids under full access (#680).
    func testMeasureAssetIDsInAlbum() async throws {
        let fixture = try await fixture()
        var read = 0
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            read = library.assetIDs(inAlbum: fixture.albumID).count
        }
        XCTAssertEqual(read, fixture.ids.count)
    }

    // MARK: - Counting

    /// The record list's count of an album without fallback ids: the fetch
    /// result's own count.
    func testMeasureAlbumPhotoCount() async throws {
        let fixture = try await fixture()
        var count: Int?
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            count = library.photoCount(albumIdentifier: fixture.albumID, fallbackIDs: [])
        }
        XCTAssertEqual(count, fixture.ids.count)
    }

    /// The count of an album whose record also has 500 fallback ids: the
    /// path that reads every asset to merge them.
    func testMeasureAlbumPhotoCountWithFallback500() async throws {
        let fixture = try await fixture()
        let ids = fallbackIDs
        var count: Int?
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            count = library.photoCount(albumIdentifier: fixture.albumID, fallbackIDs: ids)
        }
        XCTAssertEqual(count, fixture.ids.count)
    }

    // MARK: - The wall over PhotoKit

    private func measureWallReload(fallbackIDs: [String], fixture: Fixture) throws {
        let store = makeStore()
        let profile = try store.add(CameraProfile(name: "perf811",
                                                  startDate: DateFixture.components(1970, 1, 1),
                                                  displayUnits: [.month, .day],
                                                  albumIdentifier: fixture.albumID,
                                                  fallbackAssetIDs: fallbackIDs))
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library,
                                   todayText: { _ in "" }, defaults: defaults)
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            model.reload()
        }
        XCTAssertEqual(model.photoIDs.count, fixture.ids.count)
    }

    /// `PhotoWallModel.reload()` end to end: PhotoKit read plus the marks.
    func testMeasureWallReload() async throws {
        try measureWallReload(fallbackIDs: [], fixture: try await fixture())
    }

    /// The same with 500 fallback ids, which adds the by-id fetch and the
    /// album-ids read.
    func testMeasureWallReloadWithFallback500() async throws {
        let fixture = try await fixture()
        try measureWallReload(fallbackIDs: fallbackIDs, fixture: fixture)
    }

    /// `PhotoDetailModel.reload()` end to end.
    func testMeasureDetailReload() async throws {
        let fixture = try await fixture()
        let store = makeStore()
        let profile = try store.add(CameraProfile(name: "perf811",
                                                  startDate: DateFixture.components(1970, 1, 1),
                                                  albumIdentifier: fixture.albumID))
        let start = try XCTUnwrap(library.photos(albumIdentifier: fixture.albumID, fallbackIDs: []).last)
        let model = PhotoDetailModel(profileID: profile.id, startingAt: start.id, store: store, library: library)
        measure(metrics: [XCTClockMetric()], options: PerformanceMeasurement.options) {
            model.reload()
        }
        XCTAssertEqual(model.photos.count, fixture.ids.count)
    }
}
