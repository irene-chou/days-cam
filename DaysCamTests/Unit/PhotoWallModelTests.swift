import Photos
import UIKit
import XCTest
@testable import DaysCam

/// A fake library whose change stream the test can fire.
@MainActor
private final class ChangingLibrary: RecordAlbumLibrary {
    let base: FakeRecordAlbumLibrary
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init(base: FakeRecordAlbumLibrary) {
        self.base = base
        (stream, continuation) = AsyncStream<Void>.makeStream()
    }

    func fireChange() { continuation.yield() }

    /// How many times the wall re-read the photos / the album's ids (#739).
    private(set) var photosCalls = 0
    private(set) var assetIDsCalls = 0
    func assetIDs(inAlbum albumIdentifier: String) -> Set<String> {
        assetIDsCalls += 1
        return base.assetIDs(inAlbum: albumIdentifier)
    }

    func authorizationStatus() -> PHAuthorizationStatus { base.authorizationStatus() }
    func requestReadWriteAccess() async -> PHAuthorizationStatus { await base.requestReadWriteAccess() }
    func photos(albumIdentifier: String?, fallbackIDs: [String]) -> [RecordPhoto] {
        photosCalls += 1
        return base.photos(albumIdentifier: albumIdentifier, fallbackIDs: fallbackIDs)
    }
    func photoCount(albumIdentifier: String?, fallbackIDs: [String]) -> Int? {
        base.photoCount(albumIdentifier: albumIdentifier, fallbackIDs: fallbackIDs)
    }
    func userAlbums() -> [AlbumSummary] { base.userAlbums() }
    func addAssets(_ ids: [String], albumIdentifier: String?, albumTitle: String) async throws -> String {
        try await base.addAssets(ids, albumIdentifier: albumIdentifier, albumTitle: albumTitle)
    }
    func removeAssets(_ ids: [String], fromAlbum albumIdentifier: String) async throws {
        try await base.removeAssets(ids, fromAlbum: albumIdentifier)
    }
    func deleteAssets(_ ids: [String]) async -> Bool { await base.deleteAssets(ids) }
    func createAlbum(title: String) async throws -> String { try await base.createAlbum(title: title) }
    func changes() -> AsyncStream<Void> { stream }
    func thumbnail(id: String, targetSize: CGSize) async -> UIImage? { await base.thumbnail(id: id, targetSize: targetSize) }
    func displayImage(id: String, targetSize: CGSize) async -> UIImage? { await base.displayImage(id: id, targetSize: targetSize) }
    func fullImage(id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage {
        try await base.fullImage(id: id, progress: progress)
    }
}

/// #618 acceptance 1–6 and 8–10: the wall's marks, months, adding and
/// following the library, over a real `ProfileStore` and a fake library.
@MainActor
final class PhotoWallModelTests: XCTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private var defaults = UserDefaults.standard
    private var suiteName = ""
    private let calendar = DateFixture.taipei

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PhotoWallModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "PhotoWallModelTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    private func makeStore(start: DateComponents = DateFixture.components(2026, 1, 1),
                           rule: CountingRule = .dayOne,
                           albumIdentifier: String? = nil) throws -> (ProfileStore, CameraProfile) {
        let store = ProfileStore(directory: directory, calendar: calendar,
                                 now: { DateFixture.date(2026, 1, 10, hour: 8) ?? Date(timeIntervalSince1970: 0) },
                                 defaults: defaults, scheduler: ProfileStore.immediateScheduler)
        store.load()
        let profile = try store.add(CameraProfile(name: "小寶", startDate: start, countingRule: rule,
                                                  albumIdentifier: albumIdentifier))
        return (store, profile)
    }

    private func asset(_ id: String, _ month: Int, _ day: Int, year: Int = 2026) -> FakeRecordAlbumLibrary.Asset {
        FakeRecordAlbumLibrary.Asset(id: id, creationDate: DateFixture.date(year, month, day, hour: 15))
    }

    private func makeModel(store: ProfileStore, profile: CameraProfile, library: any RecordAlbumLibrary) -> PhotoWallModel {
        PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                       todayText: { _ in "今天第 10 天" })
    }

    private func texts(_ model: PhotoWallModel) -> [String] {
        model.sections.flatMap(\.cells).map { $0.dayTexts[0] }
    }

    private func fiveJanuaryPhotos() -> FakeRecordAlbumLibrary {
        let assets = (6...10).map { asset("p\($0)", 1, $0) }
        let album = FakeRecordAlbumLibrary.Album(id: "album", title: "小寶", assetIDs: assets.map(\.id))
        return FakeRecordAlbumLibrary(assets: assets, albums: [album])
    }

    // MARK: Marks (1–5)

    /// 1: five photos run 第 6 天 to 第 10 天, oldest first.
    func testMarksCountFromTheStartDateOldestFirst() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let model = makeModel(store: store, profile: profile, library: fiveJanuaryPhotos())
        XCTAssertEqual(texts(model), ["第 6 天", "第 7 天", "第 8 天", "第 9 天", "第 10 天"])
        XCTAssertEqual(model.content, .photos)
    }

    /// 2: a photo before the start date reads 前 N 天 and is flagged for the
    /// warm color.
    func testPhotosBeforeTheStartDateReadBeforeNDays() throws {
        let (store, profile) = try makeStore(start: DateFixture.components(2026, 1, 8), albumIdentifier: "album")
        let model = makeModel(store: store, profile: profile, library: fiveJanuaryPhotos())
        let cells = model.sections.flatMap(\.cells)
        XCTAssertEqual(cells.map { $0.dayTexts[0] }, ["前 2 天", "前 1 天", "第 1 天", "第 2 天", "第 3 天"])
        XCTAssertEqual(cells.map(\.isBeforeStart), [true, true, false, false, false])
    }

    /// 3: under dayZero the start date itself is 第 0 天.
    func testDayZeroMarksTheStartDateAsDayZero() throws {
        let (store, profile) = try makeStore(start: DateFixture.components(2026, 1, 6), rule: .dayZero,
                                             albumIdentifier: "album")
        let model = makeModel(store: store, profile: profile, library: fiveJanuaryPhotos())
        XCTAssertEqual(texts(model).first, "第 0 天")
    }

    /// 4: a photo with no date is marked 日期不明 and leads the wall.
    func testPhotoWithoutADateIsUnknown() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let undated = FakeRecordAlbumLibrary.Asset(id: "undated", creationDate: nil)
        let dated = asset("dated", 1, 5)
        let library = FakeRecordAlbumLibrary(assets: [dated, undated],
                                             albums: [.init(id: "album", title: "小寶", assetIDs: ["dated", "undated"])])
        let model = makeModel(store: store, profile: profile, library: library)
        XCTAssertEqual(texts(model), [TemplateRenderer.unknownDateText, "第 5 天"])
        XCTAssertEqual(model.sections.first?.title, PhotoWallModel.unknownMonthTitle)
    }

    /// 5: the wall's 前 N 天 is the very text the viewer and export render.
    func testBeforeStartTextMatchesTheTemplateRenderer() throws {
        let (store, profile) = try makeStore(start: DateFixture.components(2026, 1, 8), albumIdentifier: "album")
        let model = makeModel(store: store, profile: profile, library: fiveJanuaryPhotos())
        var dayCountOnly = profile
        dayCountOnly.showDayCount = true
        dayCountOnly.showDate = false
        dayCountOnly.showName = false
        let photoDate = try XCTUnwrap(DateFixture.date(2026, 1, 6, hour: 15))
        let rendered = TemplateRenderer().render(profile: dayCountOnly, capturedAt: photoDate,
                                                 calendar: calendar, moment: .photo)
        XCTAssertEqual(texts(model).first, rendered)
    }

    /// Changing the start date recomputes every mark (FR-21.3).
    func testEditingTheStartDateRecomputesTheMarks() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let model = makeModel(store: store, profile: profile, library: fiveJanuaryPhotos())
        var edited = profile
        edited.startDate = DateFixture.components(2026, 1, 8)
        try store.updateAndWait(edited)
        XCTAssertEqual(texts(model).first, "前 2 天")
        XCTAssertEqual(model.subtitle, "2026/1/8 起")
    }

    // MARK: Months (6)

    /// 6: photos across months split into sections titled "YYYY 年 M 月".
    func testPhotosSplitIntoMonthsOldestFirst() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let assets = [asset("a", 1, 31), asset("b", 2, 1), asset("c", 2, 14), asset("d", 12, 25, year: 2025)]
        let library = FakeRecordAlbumLibrary(assets: assets,
                                             albums: [.init(id: "album", title: "小寶", assetIDs: assets.map(\.id))])
        let model = makeModel(store: store, profile: profile, library: library)
        XCTAssertEqual(model.sections.map(\.title), ["2025 年 12 月", "2026 年 1 月", "2026 年 2 月"])
        XCTAssertEqual(model.sections.map { $0.cells.map(\.id) }, [["d"], ["a"], ["b", "c"]])
    }

    // MARK: Permission and states

    func testContentFollowsPermissionAndPhotos() throws {
        let (store, profile) = try makeStore()
        let empty = makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary())
        XCTAssertEqual(empty.content, .empty)
        for status in [PHAuthorizationStatus.denied, .restricted] {
            let model = makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary(status: status))
            XCTAssertEqual(model.content, .needsPermission, "\(status)")
        }
        let undecided = makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary(status: .notDetermined))
        XCTAssertEqual(undecided.content, .permissionIntro)
    }

    /// #622-1: limited access still shows the wall (or its empty state), flagged
    /// for the notice; full access is not flagged.
    func testLimitedAccessShowsTheWallWithTheNotice() throws {
        let (store, profile) = try makeStore()
        let limited = makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary(status: .limited))
        XCTAssertEqual(limited.content, .empty)
        XCTAssertTrue(limited.isLimited)
        let full = makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary())
        XCTAssertFalse(full.isLimited)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "limited-notice-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name) ?? .standard
        suite.removePersistentDomain(forName: name)
        return suite
    }

    /// #642: dismissing persists across walls; leaving limited and coming back
    /// shows the notice again.
    func testDismissedNoticeStaysHiddenUntilLimitedIsLeftAndReentered() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let defaults = freshDefaults()
        let library = fiveJanuaryPhotos()
        library.status = .limited
        func wall() -> PhotoWallModel {
            PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                           todayText: { _ in "" }, defaults: defaults)
        }
        let first = wall()
        XCTAssertTrue(first.showsLimitedNotice)
        first.dismissLimitedNotice()
        XCTAssertFalse(first.showsLimitedNotice)
        XCTAssertFalse(wall().showsLimitedNotice, "reopened wall")
        library.status = .authorized
        let second = wall()
        second.reload()
        XCTAssertFalse(second.showsLimitedNotice)
        library.status = .limited
        second.reload()
        XCTAssertTrue(second.showsLimitedNotice, "limited again")
        XCTAssertTrue(wall().showsLimitedNotice)
    }

    /// #642-2: the notice opens the Settings URL once.
    func testLimitedNoticeOpensSettingsOnce() throws {
        let (store, profile) = try makeStore()
        var opened: [URL] = []
        let model = PhotoWallModel(profileID: profile.id, store: store,
                                   library: FakeRecordAlbumLibrary(status: .limited), calendar: calendar,
                                   todayText: { _ in "" }, openSettings: { opened.append($0) },
                                   defaults: freshDefaults())
        model.openLimitedAccessSettings()
        XCTAssertEqual(opened.map(\.absoluteString), [UIApplication.openSettingsURLString])
    }

    /// #642-3: limited becomes authorized, then reload drops the notice and
    /// reads the album.
    func testReloadAfterUpgradingToFullAccessDropsTheNotice() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        library.status = .limited
        library.visibleIDs = []
        let model = makeModel(store: store, profile: profile, library: library)
        XCTAssertTrue(model.isLimited)
        library.status = .authorized
        library.visibleIDs = nil
        model.reload()
        XCTAssertFalse(model.isLimited)
        XCTAssertEqual(model.content, .photos)
    }

    /// #622-2: under limited access 「加入照片」 opens the system picker, shows
    /// no `PHPicker` and writes nothing to the library's albums.
    func testLimitedAddOpensTheSystemPickerAndWritesNoAlbum() throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(status: .limited, assets: [asset("x", 1, 3)])
        let presented = expectation(description: "system picker")
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   todayText: { _ in "" }, presentLimitedPicker: { presented.fulfill(); return [] })

        XCTAssertFalse(model.beginAddingPhotos(), "no PHPicker")
        wait(for: [presented], timeout: 2)
        XCTAssertTrue(library.albums.isEmpty, "addAssets not called")
        XCTAssertNil(store.profiles.first { $0.id == profile.id }?.albumIdentifier)
    }

    /// #640-4: photos newly selected in the system picker join this record's
    /// fallback ids only, once each, and show on its wall but not another's.
    func testLimitedPickerAppendsToThisRecordOnlyWithoutRepeats() async throws {
        let (store, first) = try makeStore()
        let second = try store.add(CameraProfile(name: "二寶", startDate: DateFixture.components(2026, 1, 1)))
        var withB = second
        withB.fallbackAssetIDs = ["B"]
        try store.updateAndWait(withB)
        let library = FakeRecordAlbumLibrary(status: .limited, assets: [asset("A", 1, 2), asset("B", 1, 3), asset("D", 1, 4)])
        library.visibleIDs = ["A", "B"]
        var picks: [[String]] = [["D"], ["D", "B", "D"]]
        let wall = PhotoWallModel(profileID: second.id, store: store, library: library, calendar: calendar,
                                  todayText: { _ in "" }, presentLimitedPicker: {
                                      library.visibleIDs?.formUnion(picks.first ?? [])
                                      return picks.isEmpty ? [] : picks.removeFirst()
                                  })
        let otherWall = makeModel(store: store, profile: first, library: library)

        await wall.addFromLimitedPicker()
        XCTAssertEqual(store.profiles.first { $0.id == second.id }?.fallbackAssetIDs, ["B", "D"], "640-4")
        XCTAssertEqual(wall.photoIDs, ["B", "D"], "640-4")
        XCTAssertEqual(store.profiles.first { $0.id == first.id }?.fallbackAssetIDs, [], "640-4 record 1 untouched")
        XCTAssertEqual(otherWall.photoIDs, [], "640-4 record 1 does not show D")

        await wall.addFromLimitedPicker()
        XCTAssertEqual(store.profiles.first { $0.id == second.id }?.fallbackAssetIDs, ["B", "D"], "640-4 no repeats")
    }

    /// #640-4: the dedup keeps the existing order and the picked order.
    func testAppendingNewKeepsOrderAndSkipsRepeats() {
        XCTAssertEqual(PhotoWallModel.appendingNew(["c", "a", "d", "c"], to: ["a", "b"]), ["a", "b", "c", "d"])
        XCTAssertEqual(PhotoWallModel.appendingNew([], to: ["a"]), ["a"])
    }

    /// #640-3: a photo taken in record 1 under limited access (no album)
    /// shows on record 1's wall only.
    func testLimitedCaptureShowsOnlyOnItsOwnRecord() throws {
        let (store, first) = try makeStore()
        let second = try store.add(CameraProfile(name: "二寶", startDate: DateFixture.components(2026, 1, 1)))
        let library = FakeRecordAlbumLibrary(status: .limited, assets: [asset("old", 1, 2)])
        library.visibleIDs = ["old"]
        let firstWall = makeModel(store: store, profile: first, library: library)
        let secondWall = makeModel(store: store, profile: second, library: library)
        let before = (firstWall.photoIDs.count, secondWall.photoIDs.count)

        library.addAsset(asset("new", 1, 10))
        library.visibleIDs?.insert("new")
        CameraScreenModel.record(RecordSaveOutcome(assetID: "new", albumID: nil),
                                 savedFor: .init(profileID: first.id, albumTitle: first.name, aspectRatio: .threeByFour),
                                 albumAtSave: nil, in: store, reportWriteFailure: { XCTFail("\($0)") })
        firstWall.reload()
        secondWall.reload()
        XCTAssertEqual(firstWall.photoIDs.count, before.0 + 1, "640-3")
        XCTAssertEqual(secondWall.photoIDs.count, before.1, "640-3")
        XCTAssertEqual(firstWall.photoIDs, ["new"])
    }

    /// #622-2: under full access the caller still shows its own picker.
    func testFullAccessAddLeavesThePickerToTheCaller() throws {
        let (store, profile) = try makeStore()
        var presented = 0
        let model = PhotoWallModel(profileID: profile.id, store: store, library: FakeRecordAlbumLibrary(),
                                   calendar: calendar, todayText: { _ in "" }, presentLimitedPicker: { presented += 1; return [] })
        XCTAssertTrue(model.beginAddingPhotos())
        XCTAssertEqual(presented, 0)
    }

    /// #622-5: coming back from Settings with access granted swaps the
    /// permission page for the wall; withdrawing it swaps back.
    func testReloadRereadsTheAuthorization() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        library.status = .denied
        let model = makeModel(store: store, profile: profile, library: library)
        XCTAssertEqual(model.content, .needsPermission)

        library.status = .authorized
        model.reload()
        XCTAssertEqual(model.content, .photos)
        XCTAssertFalse(model.isLimited)

        library.status = .denied
        model.reload()
        XCTAssertEqual(model.content, .needsPermission)
    }

    /// #651-11: undecided, entering shows the intro without asking; going
    /// back and coming again shows it again; "繼續" asks exactly once.
    func testUndecidedShowsTheIntroAndOnlyContinueAsks() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        library.status = .notDetermined
        let first = makeModel(store: store, profile: profile, library: library)
        await first.prepare()
        XCTAssertEqual(first.content, .permissionIntro)
        XCTAssertEqual(library.accessRequestCount, 0)

        let again = makeModel(store: store, profile: profile, library: library)
        await again.prepare()
        XCTAssertEqual(again.content, .permissionIntro, "11 still the intro after going back")
        XCTAssertEqual(library.accessRequestCount, 0)

        async let tap: Void = again.continueFromIntro()
        async let doubleTap: Void = again.continueFromIntro()
        _ = await (tap, doubleTap)
        XCTAssertEqual(library.accessRequestCount, 1, "11 asked once")
        XCTAssertEqual(again.content, .photos)
    }

    /// #651-13: what "繼續" leads to, by the answer. Full access backfills
    /// before the wall reloads.
    func testContinueFromIntroFollowsTheAnswer() async throws {
        let (store, profile) = try makeStore()
        var log: [String] = []
        let full = FakeRecordAlbumLibrary(status: .notDetermined)
        let fullModel = PhotoWallModel(profileID: profile.id, store: store, library: full, calendar: calendar,
                                       todayText: { _ in "" },
                                       backfillAlbums: { log.append("backfill \(full.status == .authorized)") })
        await fullModel.continueFromIntro()
        XCTAssertEqual(log, ["backfill true"])
        XCTAssertEqual(fullModel.content, .empty)
        XCTAssertFalse(fullModel.isLimited)

        let limited = FakeRecordAlbumLibrary(status: .notDetermined)
        limited.grants = .limited
        let limitedModel = PhotoWallModel(profileID: profile.id, store: store, library: limited, calendar: calendar,
                                          todayText: { _ in "" }, backfillAlbums: { log.append("limited") },
                                          defaults: defaults)
        await limitedModel.continueFromIntro()
        XCTAssertEqual(limitedModel.content, .empty)
        XCTAssertTrue(limitedModel.showsLimitedNotice)

        let denied = FakeRecordAlbumLibrary(status: .notDetermined)
        denied.grants = .denied
        let deniedModel = PhotoWallModel(profileID: profile.id, store: store, library: denied, calendar: calendar,
                                         todayText: { _ in "" }, backfillAlbums: { log.append("denied") })
        await deniedModel.continueFromIntro()
        XCTAssertEqual(deniedModel.content, .needsPermission)
        XCTAssertEqual(log, ["backfill true"], "only full access backfills")
    }

    /// #651-15: the empty state's line by access.
    func testEmptyMessageFollowsAccess() throws {
        let (store, profile) = try makeStore()
        XCTAssertEqual(makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary()).emptyMessage,
                       "用相機拍一張，或在「照片」App 把照片加入「小寶」，會自動出現在這裡")
        XCTAssertEqual(makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary(status: .limited)).emptyMessage,
                       "用相機拍一張，或按左下角加入照片")
    }

    // MARK: Adding (8, 9)

    /// 8: a record with no album gets the new album's id, and the wall shows
    /// the added photos.
    func testAddingPhotosCreatesTheAlbumAndStoresItsID() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3), asset("y", 1, 4)])
        let model = makeModel(store: store, profile: profile, library: library)
        XCTAssertEqual(model.content, .empty)

        await model.addPhotos(ids: ["x", "y"])

        let stored = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
        let albumID = try XCTUnwrap(stored.albumIdentifier)
        XCTAssertEqual(library.userAlbums().first { $0.id == albumID }?.title, "小寶")
        XCTAssertEqual(texts(model), ["第 3 天", "第 4 天"])
        XCTAssertNil(model.errorMessage)
    }

    /// 8: a bound album keeps its id.
    func testAddingToABoundAlbumKeepsTheID() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        library.addAsset(asset("new", 1, 2))
        let model = makeModel(store: store, profile: profile, library: library)
        await model.addPhotos(ids: ["new"])
        XCTAssertEqual(store.profiles.first { $0.id == profile.id }?.albumIdentifier, "album")
        XCTAssertEqual(texts(model).first, "第 2 天")
    }

    /// #663-2: an add whose library call never answers reports a failure
    /// after the timeout, not success, and leaves the record alone.
    func testAddThatNeverAnswersTimesOutWithAnError() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3)])
        let latch = AlbumCreationLatch()
        library.onAddAssets = { await latch.hold() }
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   saveCoordinator: CaptureSaveCoordinator(workTimeout: 0.2),
                                   todayText: { _ in "今天第 10 天" })

        await model.addPhotos(ids: ["x"])

        XCTAssertEqual(model.errorMessage, "照片庫沒有回應，請再試一次。")
        XCTAssertNil(store.profiles.first { $0.id == profile.id }?.albumIdentifier)
        latch.release()
    }

    /// 9: a failure shows an error, leaves the wall and the record alone.
    func testFailedAddShowsAnErrorAndChangesNothing() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3)])
        library.failure = .failed("相簿忙碌中")
        let model = makeModel(store: store, profile: profile, library: library)

        await model.addPhotos(ids: ["x"])

        XCTAssertEqual(model.errorMessage, "相簿忙碌中")
        XCTAssertEqual(model.content, .empty)
        XCTAssertNil(store.profiles.first { $0.id == profile.id }?.albumIdentifier)
    }

    // MARK: Following the library (10)

    /// 10: a change event from the library reloads the wall.
    func testLibraryChangeReloadsTheWall() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let base = fiveJanuaryPhotos()
        let library = ChangingLibrary(base: base)
        let model = makeModel(store: store, profile: profile, library: library)
        model.startObservingLibrary()
        XCTAssertEqual(model.photoIDs.count, 5)

        base.removeFromLibrary("p6")
        library.fireChange()
        for _ in 0..<50 where model.photoIDs.count != 4 { try await Task.sleep(nanoseconds: 20_000_000) }

        XCTAssertEqual(model.photoIDs, ["p7", "p8", "p9", "p10"])
        model.stopObservingLibrary()
    }
}

/// #648: selection mode, slide selection and removing or deleting the
/// selection (acceptance 3, 4, 6–10).
extension PhotoWallModelTests {
    private func selectingModel(_ library: FakeRecordAlbumLibrary, store: ProfileStore,
                                profile: CameraProfile) -> PhotoWallModel {
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   todayText: { _ in "" }, defaults: freshDefaults(),
                                   scheduleAfter: { _, _ in })
        model.announce = { _ in }
        model.beginSelecting()
        return model
    }

    /// 3: 全選 ticks every photo, 取消全選 clears, 取消 leaves and clears.
    func testSelectAllDeselectAllAndCancel() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let model = selectingModel(fiveJanuaryPhotos(), store: store, profile: profile)
        XCTAssertTrue(model.isSelecting)
        XCTAssertEqual(model.selectionTitle, "選取照片")
        XCTAssertFalse(model.isAllSelected)

        model.selectAll()
        XCTAssertEqual(model.selectedIDs, ["p6", "p7", "p8", "p9", "p10"])
        XCTAssertTrue(model.isAllSelected)
        XCTAssertEqual(model.selectionTitle, "已選 5 張")
        model.deselectAll()
        XCTAssertTrue(model.selectedIDs.isEmpty)

        model.toggle("p7")
        model.toggle("p9")
        XCTAssertEqual(model.selectionTitle, "已選 2 張")
        model.toggle("p7")
        XCTAssertEqual(model.selectedIDs, ["p9"])
        model.endSelecting()
        XCTAssertFalse(model.isSelecting)
        XCTAssertTrue(model.selectedIDs.isEmpty)
    }

    /// 12 (model side): an empty record cannot enter selection.
    func testEmptyRecordCannotSelect() throws {
        let (store, profile) = try makeStore()
        let model = makeModel(store: store, profile: profile, library: FakeRecordAlbumLibrary())
        XCTAssertFalse(model.canSelect)
        model.beginSelecting()
        XCTAssertFalse(model.isSelecting)
    }

    /// 4: from an unticked anchor the range ticks; from a ticked one it
    /// unticks; shrinking restores what the range leaves.
    func testSlideSelectionTicksUnticksAndRestores() {
        let ids = ["a", "b", "c", "d", "e", "f"]
        let original: Set<String> = ["e"]
        XCTAssertEqual(PhotoWallModel.slideSelection(anchor: 1, current: 3, original: original, ids: ids),
                       ["b", "c", "d", "e"])
        XCTAssertEqual(PhotoWallModel.slideSelection(anchor: 1, current: 5, original: original, ids: ids),
                       ["b", "c", "d", "e", "f"])
        XCTAssertEqual(PhotoWallModel.slideSelection(anchor: 1, current: 2, original: original, ids: ids),
                       ["b", "c", "e"], "shrinking restores d and f")
        XCTAssertEqual(PhotoWallModel.slideSelection(anchor: 3, current: 0, original: original, ids: ids),
                       ["a", "b", "c", "d", "e"], "backwards")

        let ticked: Set<String> = ["b", "c", "d", "f"]
        XCTAssertEqual(PhotoWallModel.slideSelection(anchor: 2, current: 4, original: ticked, ids: ids),
                       ["b", "f"], "a ticked anchor unticks the range")
        XCTAssertEqual(PhotoWallModel.slideSelection(anchor: 2, current: 2, original: ticked, ids: ids),
                       ["b", "d", "f"])
    }

    /// 4: the model's drag runs the same rule from the ticks it started with.
    func testDragUsesTheTicksFromWhenItBegan() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let model = selectingModel(fiveJanuaryPhotos(), store: store, profile: profile)
        model.toggle("p10")
        model.beginDrag(at: 1)
        XCTAssertEqual(model.selectedIDs, ["p7", "p10"])
        model.dragSelection(to: 4)
        XCTAssertEqual(model.selectedIDs, ["p7", "p8", "p9", "p10"])
        model.dragSelection(to: 2)
        XCTAssertEqual(model.selectedIDs, ["p7", "p8", "p10"])
        model.endDrag()
        model.dragSelection(to: 0)
        XCTAssertEqual(model.selectedIDs, ["p7", "p8", "p10"], "no drag, no change")
    }

    /// 6: only undated photos ticked → 匯出 off; any dated one → on.
    func testExportNeedsADatedPhoto() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let assets = [FakeRecordAlbumLibrary.Asset(id: "u1"), FakeRecordAlbumLibrary.Asset(id: "u2"), asset("d", 1, 5)]
        let library = FakeRecordAlbumLibrary(assets: assets,
                                             albums: [.init(id: "album", title: "小寶", assetIDs: assets.map(\.id))])
        let model = selectingModel(library, store: store, profile: profile)
        XCTAssertFalse(model.canExportSelection, "nothing ticked")
        model.toggle("u1")
        model.toggle("u2")
        XCTAssertFalse(model.canExportSelection)
        XCTAssertFalse(model.selectedIDs.isEmpty, "刪除 stays usable")
        model.toggle("d")
        XCTAssertTrue(model.canExportSelection)
    }

    /// 7: the dialog's title and delete button for one and for several.
    func testDialogWordingForOneAndSeveral() {
        XCTAssertEqual(RemoveOrDeleteDialog.title(recordName: "小寶", count: 2),
                       "要從「小寶」移除這 2 張照片，還是從「照片」App 刪除？")
        XCTAssertEqual(RemoveOrDeleteDialog.title(recordName: "小寶", count: 1),
                       "要從「小寶」移除這張照片，還是從「照片」App 刪除？")
        XCTAssertEqual(RemoveOrDeleteDialog.deleteTitle(count: 2), "刪除 2 張照片")
        XCTAssertEqual(RemoveOrDeleteDialog.deleteTitle(count: 1), "刪除照片")
    }

    /// 8: removing two takes them out of the album in one call and out of
    /// `fallbackAssetIDs`, leaves the rest of the profile, toasts and ends
    /// selection; the photos stay in the library.
    func testRemoveSelectedTakesThemOutInOneCall() async throws {
        let (store, created) = try makeStore(albumIdentifier: "album")
        var profile = created
        let library = fiveJanuaryPhotos()
        library.addAsset(asset("f1", 1, 4))
        profile.fallbackAssetIDs = ["f1", "keep"]
        try store.updateAndWait(profile)
        let model = selectingModel(library, store: store, profile: profile)
        var announced: [String] = []
        model.announce = { announced.append($0) }
        model.toggle("f1")
        model.toggle("p8")

        await model.removeSelected()

        XCTAssertEqual(library.removeCalls, [["f1", "p8"]])
        let saved = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
        XCTAssertEqual(saved.fallbackAssetIDs, ["keep"])
        XCTAssertEqual(saved.albumIdentifier, "album")
        XCTAssertEqual(saved.name, profile.name)
        XCTAssertEqual(saved.style, profile.style)
        XCTAssertEqual(model.photoIDs, ["p6", "p7", "p9", "p10"])
        XCTAssertEqual(library.assets.count, 6, "still in 照片")
        XCTAssertEqual(model.toastState?.message, "已從相簿移除 2 張")
        XCTAssertEqual(announced, ["已從相簿移除 2 張"])
        XCTAssertFalse(model.isSelecting)
        XCTAssertNil(model.errorMessage)
    }

    /// 8: under limited access only `fallbackAssetIDs` changes; the album is
    /// not touched.
    func testRemoveSelectedUnderLimitedOnlyTouchesFallbackIDs() async throws {
        let (store, created) = try makeStore(albumIdentifier: "album")
        var profile = created
        let library = fiveJanuaryPhotos()
        library.status = .limited
        profile.fallbackAssetIDs = ["p6", "p7", "p8"]
        try store.updateAndWait(profile)
        let model = selectingModel(library, store: store, profile: profile)
        XCTAssertEqual(model.photoIDs, ["p6", "p7", "p8"])
        model.toggle("p6")
        model.toggle("p8")

        await model.removeSelected()

        XCTAssertTrue(library.removeCalls.isEmpty)
        XCTAssertEqual(library.albums.first?.assetIDs.count, 5)
        XCTAssertEqual(store.profiles.first { $0.id == profile.id }?.fallbackAssetIDs, ["p7"])
        XCTAssertEqual(model.photoIDs, ["p7"])
        XCTAssertEqual(model.toastState?.message, "已從相簿移除 2 張")
    }

    /// 9: a permission failure shows the new wording, keeps the selection
    /// and toasts nothing.
    func testRemoveFailureKeepsTheSelection() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        library.failure = .permissionDenied
        let model = selectingModel(library, store: store, profile: profile)
        model.toggle("p6")
        model.toggle("p7")

        await model.removeSelected()

        XCTAssertEqual(model.errorMessage, "需要「照片」權限才能從相簿移除。")
        XCTAssertEqual(model.errorTitle, PhotoWallModel.removeFailedTitle)
        XCTAssertEqual(model.selectedIDs, ["p6", "p7"])
        XCTAssertTrue(model.isSelecting)
        XCTAssertNil(model.toastState)
        XCTAssertEqual(model.photoIDs.count, 5)
    }

    /// 10: delete passes all ids at once; a cancel changes nothing.
    func testDeleteCancelledChangesNothing() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        library.confirmsDeletion = false
        let model = selectingModel(library, store: store, profile: profile)
        model.toggle("p9")
        model.toggle("p6")
        model.toggle("p7")

        await model.deleteSelected()

        XCTAssertEqual(library.deleteCalls, [["p6", "p7", "p9"]])
        XCTAssertEqual(model.photoIDs.count, 5)
        XCTAssertEqual(model.selectedIDs, ["p6", "p7", "p9"])
        XCTAssertTrue(model.isSelecting)
        XCTAssertNil(model.toastState)
        XCTAssertNil(model.errorMessage)
    }

    /// 10: a confirmed delete toasts "已刪除 N 張" and ends selection.
    func testDeleteConfirmedToastsAndEndsSelection() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        let model = selectingModel(library, store: store, profile: profile)
        model.toggle("p6")
        model.toggle("p10")

        await model.deleteSelected()

        XCTAssertEqual(library.deleteCalls, [["p6", "p10"]])
        XCTAssertEqual(model.photoIDs, ["p7", "p8", "p9"])
        XCTAssertEqual(model.toastState?.message, "已刪除 2 張")
        XCTAssertFalse(model.isSelecting)
        XCTAssertTrue(model.selectedIDs.isEmpty)
    }

    /// FR-17.8: a ticked photo deleted elsewhere drops out of the selection.
    func testReloadDropsTicksOnPhotosNoLongerShown() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = fiveJanuaryPhotos()
        let model = selectingModel(library, store: store, profile: profile)
        model.toggle("p6")
        model.toggle("p7")
        library.removeFromLibrary("p6")
        model.reload()
        XCTAssertEqual(model.selectedIDs, ["p7"])
    }
}

/// #680: under full access, the photos the record holds in
/// `fallbackAssetIDs` but not in its album go into the album in one tap
/// (acceptance 1–8).
extension PhotoWallModelTests {
    /// p6…p10 in the album; f1…f3 only in the library. The record lists
    /// f1…f3, p7 (already in the album), a deleted photo and f1 again.
    private func fallbackLibrary(status: PHAuthorizationStatus = .authorized) -> FakeRecordAlbumLibrary {
        let library = fiveJanuaryPhotos()
        library.status = status
        (1...3).forEach { library.addAsset(asset("f\($0)", 1, $0)) }
        return library
    }

    private static let fallbackIDs = ["f1", "f2", "p7", "gone", "f3", "f1"]

    private func syncingModel(_ library: FakeRecordAlbumLibrary, albumIdentifier: String? = "album",
                              coordinator: CaptureSaveCoordinator? = nil)
        throws -> (PhotoWallModel, ProfileStore, CameraProfile) {
        let (store, added) = try makeStore(albumIdentifier: albumIdentifier)
        var profile = added
        profile.fallbackAssetIDs = Self.fallbackIDs
        profile = try store.updateAndWait(profile)
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   saveCoordinator: coordinator, todayText: { _ in "" },
                                   defaults: freshDefaults(), scheduleAfter: { _, _ in })
        model.announce = { _ in }
        return (model, store, profile)
    }

    private func storedFallback(_ store: ProfileStore, _ profile: CameraProfile) -> [String]? {
        store.profiles.first { $0.id == profile.id }?.fallbackAssetIDs
    }

    /// 1, 4: three fallback photos outside the album count, in list order;
    /// one already in the album, a deleted one and a repeat do not.
    func testNoticeCountsFallbackPhotosOutsideTheAlbum() throws {
        let (model, _, _) = try syncingModel(fallbackLibrary())
        XCTAssertEqual(model.albumSyncIDs, ["f1", "f2", "f3"])
        XCTAssertTrue(model.showsAlbumSyncNotice)
        XCTAssertEqual(model.albumSyncTitle, "3 張照片還不在「照片」App 裡的「小寶」")
    }

    /// 2: no notice under limited, undecided or denied access (limited reads
    /// no album), with every fallback photo in the album, or while selecting.
    func testNoNoticeWithoutFullAccessAllInAlbumOrSelecting() throws {
        for status in [PHAuthorizationStatus.limited, .notDetermined, .denied, .restricted] {
            let library = fallbackLibrary(status: status)
            let (model, _, _) = try syncingModel(library)
            XCTAssertEqual(model.albumSyncIDs, [], "\(status.rawValue)")
            XCTAssertFalse(model.showsAlbumSyncNotice, "\(status.rawValue)")
            XCTAssertEqual(library.albumReadCount, 0, "\(status.rawValue)")
        }

        let library = fiveJanuaryPhotos()
        let (store, added) = try makeStore(albumIdentifier: "album")
        var profile = added
        profile.fallbackAssetIDs = ["p7", "p8"]
        _ = try store.updateAndWait(profile)
        let inAlbum = makeModel(store: store, profile: profile, library: library)
        XCTAssertEqual(inAlbum.albumSyncIDs, [])
        XCTAssertFalse(inAlbum.showsAlbumSyncNotice)

        let (selecting, _, _) = try syncingModel(fallbackLibrary())
        selecting.beginSelecting()
        XCTAssertFalse(selecting.showsAlbumSyncNotice)
        selecting.endSelecting()
        XCTAssertTrue(selecting.showsAlbumSyncNotice)
    }

    /// 3, 4, 8: 加進相簿 puts the three in the bound album, takes them off
    /// `fallbackAssetIDs`, toasts and speaks, and the notice goes; the wall
    /// keeps the same photos in the same order.
    func testAddingMovesThemIntoTheAlbum() async throws {
        let library = fallbackLibrary()
        let (store, added) = try makeStore(albumIdentifier: "album")
        var profile = added
        profile.fallbackAssetIDs = Self.fallbackIDs
        profile = try store.updateAndWait(profile)
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   todayText: { _ in "" }, defaults: freshDefaults(), scheduleAfter: { _, _ in })
        var announced: [String] = []
        model.announce = { announced.append($0) }
        let wallBefore = model.photoIDs

        await model.addFallbackPhotosToAlbum()

        XCTAssertEqual(library.albums.map(\.id), ["album"])
        XCTAssertEqual(library.albums.first?.assetIDs, ["p6", "p7", "p8", "p9", "p10", "f1", "f2", "f3"])
        XCTAssertEqual(storedFallback(store, profile), ["p7", "gone"])
        XCTAssertEqual(store.profiles.first { $0.id == profile.id }?.albumIdentifier, "album")
        XCTAssertEqual(model.toastState?.message, "已將 3 張加進「照片」App 裡的「小寶」")
        XCTAssertEqual(announced, ["已將 3 張加進「照片」App 裡的「小寶」"])
        XCTAssertEqual(model.albumSyncIDs, [])
        XCTAssertFalse(model.showsAlbumSyncNotice)
        XCTAssertFalse(model.isSyncingAlbum)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.photoIDs, wallBefore)
    }

    /// 5: no album yet, or the bound one deleted in 「照片」: one album is
    /// made with the record's photos (p7 counts too: it is in an album the
    /// record is not bound to), bound, and they leave `fallbackAssetIDs`.
    func testAddingWithoutAnAlbumMakesExactlyOne() async throws {
        for bound in [nil, "deleted"] as [String?] {
            let library = fallbackLibrary()
            let (model, store, profile) = try syncingModel(library, albumIdentifier: bound)
            XCTAssertEqual(model.albumSyncIDs, ["f1", "f2", "p7", "f3"], String(describing: bound))
            let wallBefore = model.photoIDs

            await model.addFallbackPhotosToAlbum()

            let made = library.albums.filter { $0.id != "album" }
            XCTAssertEqual(made.count, 1, String(describing: bound))
            XCTAssertEqual(made.first?.title, "小寶")
            XCTAssertEqual(made.first?.assetIDs, ["f1", "f2", "p7", "f3"])
            let stored = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
            XCTAssertEqual(stored.albumIdentifier, made.first?.id)
            XCTAssertEqual(stored.fallbackAssetIDs, ["gone"])
            XCTAssertEqual(model.toastState?.message, "已將 4 張加進「照片」App 裡的「小寶」")
            XCTAssertFalse(model.showsAlbumSyncNotice)
            XCTAssertEqual(model.photoIDs, wallBefore)
        }
    }

    /// 6: a refused add leaves `fallbackAssetIDs` alone, shows the add
    /// failure alert, keeps the notice and toasts nothing.
    func testFailedAddKeepsTheFallbackAndTheNotice() async throws {
        let library = fallbackLibrary()
        library.failure = .failed("相簿忙碌中")
        let (model, store, profile) = try syncingModel(library)

        await model.addFallbackPhotosToAlbum()

        XCTAssertEqual(model.errorTitle, PhotoWallModel.addFailedTitle)
        XCTAssertEqual(model.errorMessage, "相簿忙碌中")
        XCTAssertEqual(storedFallback(store, profile), Self.fallbackIDs)
        XCTAssertTrue(model.showsAlbumSyncNotice)
        XCTAssertNil(model.toastState)
        XCTAssertFalse(model.isSyncingAlbum)
    }

    /// 7: a photo saved and a setting changed while the add runs both
    /// survive; only the three added leave `fallbackAssetIDs`.
    func testChangesMadeMeanwhileSurvive() async throws {
        let library = fallbackLibrary()
        library.addAsset(asset("new", 1, 9))
        let (model, store, profile) = try syncingModel(library)
        var changed = false
        library.onAddAssets = {
            guard !changed, var latest = store.profiles.first(where: { $0.id == profile.id }) else { return }
            changed = true
            latest.fallbackAssetIDs.append("new")
            latest.showName.toggle()
            _ = try? store.updateAndWait(latest)
        }

        await model.addFallbackPhotosToAlbum()

        let stored = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
        XCTAssertEqual(stored.fallbackAssetIDs, ["p7", "gone", "new"])
        XCTAssertNotEqual(stored.showName, profile.showName)
        XCTAssertEqual(model.albumSyncIDs, ["new"])
    }

    /// 7: rebound to another album in 日期 while the add runs, the
    /// record keeps the photos on `fallbackAssetIDs` (they went into the old
    /// album, not the new one) and the add still reports success.
    func testRebindingMeanwhileKeepsTheFallback() async throws {
        let library = fallbackLibrary()
        let (model, store, profile) = try syncingModel(library)
        library.onAddAssets = {
            guard var latest = store.profiles.first(where: { $0.id == profile.id }),
                  latest.albumIdentifier == "album" else { return }
            latest.albumIdentifier = "other"
            _ = try? store.updateAndWait(latest)
        }

        await model.addFallbackPhotosToAlbum()

        let stored = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
        XCTAssertEqual(stored.albumIdentifier, "other")
        XCTAssertEqual(stored.fallbackAssetIDs, Self.fallbackIDs)
        XCTAssertEqual(library.albums.first { $0.id == "album" }?.assetIDs.suffix(3), ["f1", "f2", "f3"])
        XCTAssertEqual(model.toastState?.message, "已將 3 張加進「照片」App 裡的「小寶」")
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(Set(model.photoIDs), ["f1", "f2", "f3", "p7"])
    }

    /// 7, #663: an add that answers after the queue gave up reports the
    /// timeout and writes nothing when it finally answers.
    func testLateAnswerWritesNothing() async throws {
        let library = fallbackLibrary()
        let latch = AlbumCreationLatch()
        library.onAddAssets = { await latch.hold() }
        let (model, store, profile) = try syncingModel(library,
                                                          coordinator: CaptureSaveCoordinator(workTimeout: 0.2))

        await model.addFallbackPhotosToAlbum()
        XCTAssertEqual(model.errorMessage, "照片庫沒有回應，請再試一次。")
        latch.release()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(storedFallback(store, profile), Self.fallbackIDs)
        XCTAssertNil(model.toastState)
    }

    /// 3: while the add runs the button is busy and a second tap does nothing.
    func testSecondTapWhileRunningDoesNothing() async throws {
        let library = fallbackLibrary()
        let latch = AlbumCreationLatch()
        var calls = 0
        library.onAddAssets = { calls += 1; await latch.hold() }
        let (model, store, profile) = try syncingModel(library)

        let first = Task { await model.addFallbackPhotosToAlbum() }
        try await latch.waitUntilHolding()
        XCTAssertTrue(model.isSyncingAlbum)
        await model.addFallbackPhotosToAlbum()
        XCTAssertEqual(calls, 1)
        latch.release()
        await first.value

        XCTAssertFalse(model.isSyncingAlbum)
        XCTAssertEqual(storedFallback(store, profile), ["p7", "gone"])
    }

    /// #713-5: the wall and photo-page day marks do not read the overlay
    /// switches, so a record with 天數／日期／名稱 all off still reads 第 N 天.
    func testDayMarkIgnoresTheOverlaySwitches() throws {
        let profile = CameraProfile(name: "小寶", startDate: DateFixture.components(2026, 1, 1),
                                    showDayCount: false, showDate: false, showName: false)
        let photoDate = try XCTUnwrap(DateFixture.date(2026, 1, 10, hour: 12))
        let mark = PhotoWallModel.dayMarkTexts(creationDate: photoDate, profile: profile, calendar: DateFixture.taipei)
        XCTAssertEqual(mark.texts, ["第 10 天"])
        XCTAssertFalse(mark.isBeforeStart)
    }

    private func marks(start: DateComponents, units: Set<DisplayUnit>, ageWording: Bool = false,
                       format: DayCountFormat = .ordinal, photo: Date?) -> (texts: [String], isBeforeStart: Bool) {
        let profile = CameraProfile(name: "小寶", startDate: start, displayUnits: units,
                                    useAgeWording: ageWording, dayCountFormat: format)
        return PhotoWallModel.dayMarkTexts(creationDate: photo, profile: profile, calendar: DateFixture.taipei)
    }

    /// #722-1: day only has one candidate, in the record's wording.
    func testDayOnlyHasOneCandidatePerWording() throws {
        let photo = DateFixture.date(2026, 1, 10, hour: 12)
        let start = DateFixture.components(2026, 1, 1)
        XCTAssertEqual(marks(start: start, units: [.day], format: .ordinal, photo: photo).texts, ["第 10 天"])
        XCTAssertEqual(marks(start: start, units: [.day], format: .plain, photo: photo).texts, ["10 天"])
        XCTAssertEqual(marks(start: start, units: [.day], format: .dayN, photo: photo).texts, ["Day 10"])
        XCTAssertEqual(marks(start: start, units: [.day], format: .dDay, photo: photo).texts, ["D+9"])
    }

    /// #722-2: month + day drops the day for the second candidate.
    func testMonthAndDayDropsTheDay() {
        let mark = marks(start: DateFixture.components(2026, 8, 5), units: [.month, .day],
                         photo: DateFixture.date(2026, 11, 11, hour: 12))
        XCTAssertEqual(mark.texts, ["3 個月又 6 天", "3 個月"])
    }

    /// #722-3: year, month, week, day shortens one unit at a time down to the year.
    func testAllUnitsShortenDownToTheYear() {
        let all: Set<DisplayUnit> = [.year, .month, .week, .day]
        let photo = DateFixture.date(2026, 2, 14, hour: 12)
        let mark = marks(start: DateFixture.components(2025, 1, 1), units: all, photo: photo)
        XCTAssertEqual(mark.texts.count, 4, "\(mark.texts)")
        XCTAssertEqual(mark.texts.last, "1 年")
        XCTAssertEqual(mark.texts[2], "1 年 1 個月")
        let age = marks(start: DateFixture.components(2025, 1, 1), units: all, ageWording: true, photo: photo)
        XCTAssertEqual(age.texts.last, "1 歲")
    }

    /// #722-4: before the start date and no date are single candidates.
    func testBeforeStartAndUnknownDateAreSingle() {
        let before = marks(start: DateFixture.components(2026, 1, 12), units: [.month, .day],
                           photo: DateFixture.date(2026, 1, 10, hour: 12))
        XCTAssertEqual(before.texts, ["前 2 天"])
        XCTAssertTrue(before.isBeforeStart)
        let unknown = marks(start: DateFixture.components(2026, 1, 12), units: [.month, .day], photo: nil)
        XCTAssertEqual(unknown.texts, ["日期不明"])
        XCTAssertFalse(unknown.isBeforeStart)
    }
}

// MARK: - #725 comparison card

extension PhotoWallModelTests {
    /// Ten photos, 2026-01-01 … 2026-01-10, in one album.
    private func tenJanuaryPhotos() -> FakeRecordAlbumLibrary {
        let assets = (1...10).map { asset("p\($0)", 1, $0) }
        return FakeRecordAlbumLibrary(assets: assets, albums: [.init(id: "album", title: "小寶", assetIDs: assets.map(\.id))])
    }

    private func comparisonModel(_ library: any RecordAlbumLibrary, store: ProfileStore,
                                 profile: CameraProfile) -> PhotoWallModel {
        PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                       todayText: { _ in "" }, defaults: defaults, scheduleAfter: { _, _ in })
    }

    /// 1: ten photos nine days apart, only days counted → 第 1 天 → 第 10 天.
    func testComparisonPairsEarliestAndLatest() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let model = comparisonModel(tenJanuaryPhotos(), store: store, profile: profile)
        let comparison = try XCTUnwrap(model.comparison, "1")
        XCTAssertEqual(comparison.earliestID, "p1")
        XCTAssertEqual(comparison.latestID, "p10")
        XCTAssertEqual(comparison.title, "第 1 天 → 第 10 天", "1")
        XCTAssertEqual(comparison.subtitle, "對比圖已準備好，點開預覽與匯出")
        XCTAssertTrue(model.showsComparison)
    }

    /// 1: one photo, or photos fewer than seven days apart → no card.
    func testComparisonNeedsTwoPhotosAWeekApart() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let one = FakeRecordAlbumLibrary(assets: [asset("p1", 1, 1)],
                                         albums: [.init(id: "album", title: "小寶", assetIDs: ["p1"])])
        XCTAssertNil(comparisonModel(one, store: store, profile: profile).comparison, "1 one photo")
        let close = (1...7).map { asset("p\($0)", 1, $0) }
        let six = FakeRecordAlbumLibrary(assets: close,
                                         albums: [.init(id: "album", title: "小寶", assetIDs: close.map(\.id))])
        let model = comparisonModel(six, store: store, profile: profile)
        XCTAssertNil(model.comparison, "1 six days apart")
        XCTAssertFalse(model.showsComparison)
    }

    /// 1: photos before the start date and undated ones take no part.
    func testComparisonSkipsPhotosBeforeStartAndUndated() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let assets = [asset("early", 12, 20, year: 2025), FakeRecordAlbumLibrary.Asset(id: "undated", creationDate: nil),
                      asset("p1", 1, 2), asset("p2", 1, 10)]
        let library = FakeRecordAlbumLibrary(assets: assets,
                                             albums: [.init(id: "album", title: "小寶", assetIDs: assets.map(\.id))])
        let comparison = try XCTUnwrap(comparisonModel(library, store: store, profile: profile).comparison)
        XCTAssertEqual(comparison.title, "第 2 天 → 第 10 天")
    }

    /// 2: the card hides while selecting and comes back after.
    func testComparisonHidesWhileSelecting() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let model = comparisonModel(tenJanuaryPhotos(), store: store, profile: profile)
        model.beginSelecting()
        XCTAssertFalse(model.showsComparison, "2")
        model.endSelecting()
        XCTAssertTrue(model.showsComparison, "2")
    }

    /// 3: the chevron collapses the card for every record and a new model
    /// (a relaunch) starts collapsed.
    func testComparisonCollapseIsRemembered() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = tenJanuaryPhotos()
        let model = comparisonModel(library, store: store, profile: profile)
        XCTAssertFalse(model.isComparisonCollapsed)
        model.toggleComparisonCollapsed()
        XCTAssertTrue(model.isComparisonCollapsed, "3")
        XCTAssertTrue(defaults.bool(forKey: PhotoWallModel.comparisonCollapsedKey))
        XCTAssertTrue(comparisonModel(library, store: store, profile: profile).isComparisonCollapsed, "3 relaunch")
        model.toggleComparisonCollapsed()
        XCTAssertFalse(comparisonModel(library, store: store, profile: profile).isComparisonCollapsed, "3")
    }

    /// 3: a new milestone expands a collapsed card once; the same milestone
    /// later leaves it collapsed.
    func testNewMilestoneExpandsTheCardOnce() throws {
        let (store, profile) = try makeStore(start: DateFixture.components(2025, 1, 10), albumIdentifier: "album")
        // 2026-01-10 is one year after the start: "滿 1 年了".
        let library = tenJanuaryPhotos()
        defaults.set(true, forKey: PhotoWallModel.comparisonCollapsedKey)
        let model = comparisonModel(library, store: store, profile: profile)
        XCTAssertEqual(model.comparison?.subtitle, "滿 1 年了")
        XCTAssertFalse(model.isComparisonCollapsed, "3 expanded on a new milestone")
        XCTAssertFalse(defaults.bool(forKey: PhotoWallModel.comparisonCollapsedKey))
        XCTAssertEqual(defaults.string(forKey: PhotoWallModel.comparisonMilestoneKey(profile.id)), "滿 1 年了")

        model.toggleComparisonCollapsed()
        model.reload()
        XCTAssertTrue(model.isComparisonCollapsed, "3 same milestone stays collapsed")
        XCTAssertTrue(comparisonModel(library, store: store, profile: profile).isComparisonCollapsed, "3")
    }

    /// 1: a library change recomputes the pair.
    func testComparisonFollowsTheWall() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = tenJanuaryPhotos()
        let model = comparisonModel(library, store: store, profile: profile)
        library.removeFromLibrary("p10")
        library.removeFromLibrary("p9")
        library.removeFromLibrary("p8")
        model.reload()
        XCTAssertNil(model.comparison, "six days apart now")
    }

    /// 7: an export toasts and speaks 已匯出; 取消 does neither.
    func testComparisonExportToastsOnTheWall() async throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = tenJanuaryPhotos()
        let model = comparisonModel(library, store: store, profile: profile)
        var announced: [String] = []
        model.announce = { announced.append($0) }
        var saves = 0

        model.openComparison(resolveFont: { _ in .pingFang },
                             compose: { _, _, _, _, _, _ in UIImage() },
                             save: { _, completion in saves += 1; completion(.success("new")) })
        let sheet = try XCTUnwrap(model.comparisonSheet)
        sheet.cancel()
        XCTAssertNil(model.comparisonSheet)
        XCTAssertNil(model.toastState)

        model.openComparison(resolveFont: { _ in .pingFang },
                             compose: { _, _, _, _, _, _ in UIImage() },
                             save: { _, completion in saves += 1; completion(.success("new")) })
        await model.comparisonSheet?.export()
        XCTAssertEqual(saves, 1, "7")
        XCTAssertNil(model.comparisonSheet, "7 closed")
        XCTAssertEqual(model.toastState?.message, "已匯出", "7")
        XCTAssertEqual(announced, ["已匯出"], "7")
    }

    // MARK: Settings changes do not re-read the library (#739)

    private func bigLibrary(count: Int) -> (FakeRecordAlbumLibrary, [FakeRecordAlbumLibrary.Asset]) {
        let assets = (0..<count).map { index -> FakeRecordAlbumLibrary.Asset in
            let date = DateFixture.date(2026, 1 + index % 9, 1 + index % 27, hour: 15)
            return FakeRecordAlbumLibrary.Asset(id: String(format: "p%04d", index), creationDate: date)
        }
        let album = FakeRecordAlbumLibrary.Album(id: "album", title: "小寶", assetIDs: assets.map(\.id))
        return (FakeRecordAlbumLibrary(assets: assets, albums: [album]), assets)
    }

    /// 1, 4: a display-only edit re-marks 500 photos without touching the library.
    func testDisplayFieldChangeRemarksWithoutReadingLibrary() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let (base, _) = bigLibrary(count: 500)
        let library = ChangingLibrary(base: base)
        let model = makeModel(store: store, profile: profile, library: library)
        let readsAfterInit = (library.photosCalls, library.assetIDsCalls)
        let before = texts(model)

        var edited = profile
        edited.displayUnits = [.year, .month, .day]
        edited.startDate = DateFixture.components(2025, 12, 1)
        try store.updateAndWait(edited)

        XCTAssertEqual(library.photosCalls, readsAfterInit.0, "1: photos not re-read")
        XCTAssertEqual(library.assetIDsCalls, readsAfterInit.1, "1: album ids not re-read")
        XCTAssertEqual(model.sections.flatMap(\.cells).count, 500)
        XCTAssertNotEqual(texts(model), before, "1: marks follow the edit")
        let expected = PhotoWallModel.sections(for: base.photos(albumIdentifier: "album", fallbackIDs: []),
                                               profile: edited, calendar: calendar)
        XCTAssertEqual(model.sections, expected, "4")
    }

    /// 2: a new album or fallback list still re-reads the photos.
    func testAlbumOrFallbackChangeStillRereads() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let (base, _) = bigLibrary(count: 5)
        let library = ChangingLibrary(base: base)
        let model = makeModel(store: store, profile: profile, library: library)
        let baseline = library.photosCalls

        var edited = profile
        edited.fallbackAssetIDs = ["p0001"]
        try store.updateAndWait(edited)
        XCTAssertEqual(library.photosCalls, baseline + 1, "2: fallback")
        edited.albumIdentifier = nil
        try store.updateAndWait(edited)
        XCTAssertEqual(library.photosCalls, baseline + 2, "2: album")
        XCTAssertEqual(model.sections.flatMap(\.cells).map(\.id), ["p0001"], "2")
    }

    /// 3: another record's change does nothing here.
    func testOtherRecordChangeDoesNothing() throws {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let other = try store.add(CameraProfile(name: "別人", startDate: DateFixture.components(2026, 1, 1),
                                                countingRule: .dayOne))
        let (base, _) = bigLibrary(count: 5)
        let library = ChangingLibrary(base: base)
        let model = makeModel(store: store, profile: profile, library: library)
        let baseline = (library.photosCalls, library.assetIDsCalls)
        let sectionsBefore = model.sections

        var edited = other
        edited.displayUnits = [.day]
        edited.fallbackAssetIDs = ["p0001"]
        try store.updateAndWait(edited)

        XCTAssertEqual(library.photosCalls, baseline.0, "3")
        XCTAssertEqual(library.assetIDsCalls, baseline.1, "3")
        XCTAssertEqual(model.sections, sectionsBefore, "3")
    }
}

/// #805: the wall says it is working while 加入照片, 從相簿移除 and 刪除 wait
/// for the library (acceptance 1–3, 7).
extension PhotoWallModelTests {
    /// 1: while the add waits, the busy state reads "正在加入 N 張照片…", was
    /// spoken once and 加入照片 is off; a second add is dropped; success
    /// clears it and shows the photos.
    func test_805_1_addingIsBusyWithTheCountUntilItEnds() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3), asset("y", 1, 4)])
        let latch = AlbumCreationLatch()
        var calls = 0
        library.onAddAssets = { calls += 1; await latch.hold() }
        let model = makeModel(store: store, profile: profile, library: library)
        var spoken: [String] = []
        model.announce = { spoken.append($0) }
        XCTAssertNil(model.addingPhotoCount)
        XCTAssertTrue(model.canAddPhotos)

        let adding = Task { await model.addPhotos(ids: ["x", "y"]) }
        try await latch.waitUntilHolding()
        XCTAssertEqual(model.addingPhotoCount, 2, "1")
        XCTAssertEqual(model.addingPhotosText, "正在加入 2 張照片…", "1")
        XCTAssertEqual(spoken, ["正在加入 2 張照片…"], "1 spoken once")
        XCTAssertFalse(model.canAddPhotos, "1")
        XCTAssertFalse(model.beginAddingPhotos(), "1 加入照片 does nothing meanwhile")
        await model.addPhotos(ids: ["x"])
        XCTAssertEqual(calls, 1, "1 a second add is dropped")
        XCTAssertEqual(model.addingPhotoCount, 2, "1 and leaves the first one's state")

        latch.release()
        await adding.value
        XCTAssertNil(model.addingPhotoCount, "1 cleared on success")
        XCTAssertNil(model.addingPhotosText, "1")
        XCTAssertTrue(model.canAddPhotos, "1")
        XCTAssertEqual(texts(model), ["第 3 天", "第 4 天"], "1")
        XCTAssertNil(model.toastState, "no success toast")
        XCTAssertNil(model.errorMessage)
    }

    /// 2: a library error clears the busy state and reports as before.
    func test_805_2_failedAddClearsBusyAndReports() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3)])
        let latch = AlbumCreationLatch()
        library.onAddAssets = { await latch.hold() }
        library.failure = .failed("相簿忙碌中")
        let model = makeModel(store: store, profile: profile, library: library)
        model.announce = { _ in }

        let adding = Task { await model.addPhotos(ids: ["x"]) }
        try await latch.waitUntilHolding()
        XCTAssertEqual(model.addingPhotoCount, 1, "2 busy before the failure")
        latch.release()
        await adding.value

        XCTAssertNil(model.addingPhotoCount, "2")
        XCTAssertTrue(model.canAddPhotos, "2")
        XCTAssertEqual(model.errorMessage, "相簿忙碌中", "2")
        XCTAssertEqual(model.errorTitle, PhotoWallModel.addFailedTitle, "2")
        XCTAssertEqual(model.content, .empty, "2")
    }

    /// 2: an add that never answers stays busy until the queue's timeout,
    /// then clears and reports the timeout.
    func test_805_2_timedOutAddClearsBusyAndReports() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3)])
        let latch = AlbumCreationLatch()
        library.onAddAssets = { await latch.hold() }
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   saveCoordinator: CaptureSaveCoordinator(workTimeout: 0.2),
                                   todayText: { _ in "今天第 10 天" })
        model.announce = { _ in }

        let adding = Task { await model.addPhotos(ids: ["x"]) }
        try await latch.waitUntilHolding()
        XCTAssertEqual(model.addingPhotoCount, 1, "2 busy while waiting")
        await adding.value

        XCTAssertNil(model.addingPhotoCount, "2")
        XCTAssertEqual(model.errorMessage, "照片庫沒有回應，請再試一次。", "2")
        latch.release()
    }

    /// 3: nothing picked never shows the busy state, speaks nothing and
    /// writes nothing.
    func test_805_3_addingNothingIsNeverBusy() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(assets: [asset("x", 1, 3)])
        var calls = 0
        library.onAddAssets = { calls += 1 }
        let model = makeModel(store: store, profile: profile, library: library)
        var spoken: [String] = []
        model.announce = { spoken.append($0) }
        var seen: [Int?] = []
        let watch = model.$addingPhotoCount.sink { seen.append($0) }

        await model.addPhotos(ids: [])

        watch.cancel()
        XCTAssertEqual(seen, [nil], "3 never set")
        XCTAssertTrue(spoken.isEmpty, "3")
        XCTAssertEqual(calls, 0, "3")
        XCTAssertNil(model.errorMessage, "3")
    }

    /// 7: "繼續" stays busy from the tap, through the system prompt, until
    /// the albums made after full access are done.
    func test_805_7_introStaysBusyThroughTheAlbumBackfill() async throws {
        let (store, profile) = try makeStore()
        let library = FakeRecordAlbumLibrary(status: .notDetermined)
        let latch = AlbumCreationLatch()
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   todayText: { _ in "" }, backfillAlbums: { await latch.hold() })
        XCTAssertFalse(model.isRequestingAccess)

        let continuing = Task { await model.continueFromIntro() }
        try await latch.waitUntilHolding()
        XCTAssertTrue(model.isRequestingAccess, "7 busy while the albums are made")
        XCTAssertEqual(model.content, .permissionIntro, "7 the intro is still up")
        latch.release()
        await continuing.value

        XCTAssertFalse(model.isRequestingAccess, "7")
        XCTAssertEqual(model.content, .empty, "7")
    }

    private func gatedSelection(ticking ids: [String]) throws -> (PhotoWallModel, GatedAlbumLibrary) {
        let (store, profile) = try makeStore(albumIdentifier: "album")
        let library = GatedAlbumLibrary(base: fiveJanuaryPhotos())
        let model = PhotoWallModel(profileID: profile.id, store: store, library: library, calendar: calendar,
                                   todayText: { _ in "" }, defaults: freshDefaults(),
                                   scheduleAfter: { _, _ in })
        model.announce = { _ in }
        model.beginSelecting()
        ids.forEach(model.toggle)
        return (model, library)
    }

    /// 7: while 從相簿移除 waits for the album, 刪除 is busy and both bar
    /// actions are off; a second removal is dropped; the end clears it.
    func test_805_7_removingSelectionIsBusyUntilItEnds() async throws {
        let (model, library) = try gatedSelection(ticking: ["p6", "p7"])
        let latch = AlbumCreationLatch()
        library.onRemoveAssets = { await latch.hold() }
        XCTAssertFalse(model.isRemovingSelection)
        XCTAssertTrue(model.canRemoveSelection)
        XCTAssertTrue(model.canExportSelection)

        let removing = Task { await model.removeSelected() }
        try await latch.waitUntilHolding()
        XCTAssertTrue(model.isRemovingSelection, "7")
        XCTAssertFalse(model.canRemoveSelection, "7")
        XCTAssertFalse(model.canExportSelection, "7")
        await model.removeSelected()
        await model.deleteSelected()
        XCTAssertEqual(library.base.removeCalls.count, 0, "7 nothing more started")
        XCTAssertTrue(library.base.deleteCalls.isEmpty, "7")

        latch.release()
        await removing.value
        XCTAssertFalse(model.isRemovingSelection, "7")
        XCTAssertEqual(library.base.removeCalls, [["p6", "p7"]], "7 one removal")
        XCTAssertEqual(model.toastState?.message, "已從相簿移除 2 張", "7")
        XCTAssertFalse(model.isSelecting)
    }

    /// 7: a failed removal clears the busy state and keeps the selection.
    func test_805_7_failedRemovalClearsBusy() async throws {
        let (model, library) = try gatedSelection(ticking: ["p6"])
        library.base.failure = .failed("壞了")

        await model.removeSelected()

        XCTAssertFalse(model.isRemovingSelection, "7")
        XCTAssertTrue(model.canRemoveSelection, "7")
        XCTAssertEqual(model.errorMessage, "壞了", "7")
        XCTAssertEqual(model.selectedIDs, ["p6"], "7")
    }

    /// 7: 刪除 is busy from the tap through the system confirmation; a cancel
    /// clears it and changes nothing.
    func test_805_7_deletingSelectionIsBusyUntilItEnds() async throws {
        let (model, library) = try gatedSelection(ticking: ["p6", "p10"])
        let latch = AlbumCreationLatch()
        library.onDeleteAssets = { await latch.hold() }

        let deleting = Task { await model.deleteSelected() }
        try await latch.waitUntilHolding()
        XCTAssertTrue(model.isRemovingSelection, "7")
        XCTAssertFalse(model.canRemoveSelection, "7")
        XCTAssertFalse(model.canExportSelection, "7")
        latch.release()
        await deleting.value
        XCTAssertFalse(model.isRemovingSelection, "7")
        XCTAssertEqual(model.toastState?.message, "已刪除 2 張", "7")

        let (cancelled, cancelledLibrary) = try gatedSelection(ticking: ["p6"])
        cancelledLibrary.base.confirmsDeletion = false
        await cancelled.deleteSelected()
        XCTAssertFalse(cancelled.isRemovingSelection, "7 cancel clears it")
        XCTAssertTrue(cancelled.canRemoveSelection, "7")
        XCTAssertEqual(cancelled.photoIDs.count, 5, "7")
    }
}
