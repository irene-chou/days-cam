import Photos
import UIKit
import XCTest
@testable import DaysCam

/// #619 acceptance 2, 3, 4, 6 and 7: the viewer's text, bake call, removal and
/// deletion, over a real `ProfileStore` and a fake library.
@MainActor
final class PhotoDetailModelTests: XCTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private var defaults = UserDefaults.standard
    private var suiteName = ""
    private let calendar = DateFixture.taipei

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PhotoDetailModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "PhotoDetailModelTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    private func makeStore(start: DateComponents = DateFixture.components(2026, 1, 1),
                           albumIdentifier: String? = "album",
                           fallbackIDs: [String] = []) throws -> (ProfileStore, CameraProfile) {
        let store = ProfileStore(directory: directory, calendar: calendar,
                                 now: { DateFixture.date(2026, 1, 10, hour: 8) ?? Date(timeIntervalSince1970: 0) },
                                 defaults: defaults, scheduler: ProfileStore.immediateScheduler)
        store.load()
        let profile = try store.add(CameraProfile(name: "小寶", startDate: start,
                                                  albumIdentifier: albumIdentifier, fallbackAssetIDs: fallbackIDs))
        return (store, profile)
    }

    private func library(albumIDs: [String]? = nil, dates: [Int?] = [6, 7, 8, 9, 10]) -> FakeRecordAlbumLibrary {
        let assets = dates.enumerated().map { index, day in
            FakeRecordAlbumLibrary.Asset(id: "p\(index + 1)",
                                         creationDate: day.flatMap { DateFixture.date(2026, 1, $0, hour: 15, minute: 7) })
        }
        let album = FakeRecordAlbumLibrary.Album(id: "album", title: "小寶", assetIDs: albumIDs ?? assets.map(\.id))
        return FakeRecordAlbumLibrary(assets: assets, albums: [album])
    }

    private func makeModel(store: ProfileStore, profile: CameraProfile, library: FakeRecordAlbumLibrary,
                           startingAt id: String = "p5",
                           bake: ExportBakeRecorder = ExportBakeRecorder()) -> PhotoDetailModel {
        PhotoDetailModel(profileID: profile.id, startingAt: id, store: store, library: library, calendar: calendar,
                         bake: { bake.bake($0, $1, $2, $3, $4, $5, $6, $7) })
    }

    // MARK: Always-on overlay (#745)

    private let size = CGSize(width: 200, height: 300)

    /// #745-3: with the layer on, the page on screen and the next one are
    /// each baked with their own photo's `creationDate`.
    func testPagesAreBakedWithTheirOwnDay() async throws {
        let (store, profile) = try makeStore()
        let recorder = ExportBakeRecorder()
        let model = makeModel(store: store, profile: profile, library: library(), startingAt: "p4", bake: recorder)
        let first = try XCTUnwrap(model.currentPhoto)
        _ = await model.pageImage(for: first, targetSize: size)
        model.selectedID = "p5"
        let next = try XCTUnwrap(model.currentPhoto)
        _ = await model.pageImage(for: next, targetSize: size)
        let texts = recorder.calls.map(\.text)
        XCTAssertEqual(texts.count, 2, "3 \(texts)")
        XCTAssertTrue(texts[0].contains("第 9 天"), "3 \(texts)")
        XCTAssertTrue(texts[1].contains("第 10 天"), "3 \(texts)")
    }

    /// #745-4: with the 疊字 layer off in the record (what the style page's
    /// switches do) the bake gets empty text; a style change reaches the next
    /// bake.
    func testStyleChangeReachesTheNextBake() async throws {
        let (store, profile) = try makeStore()
        let recorder = ExportBakeRecorder()
        let model = makeModel(store: store, profile: profile, library: library(), bake: recorder)
        let photo = try XCTUnwrap(model.currentPhoto)
        _ = await model.pageImage(for: photo, targetSize: size)
        var changed = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
        changed.showOverlay = false
        _ = try store.update(changed)
        _ = await model.pageImage(for: photo, targetSize: size)
        let texts = recorder.calls.map(\.text)
        XCTAssertEqual(texts.count, 2, "4 \(texts)")
        XCTAssertTrue(texts[0].contains("第 10 天"), "4 \(texts)")
        XCTAssertEqual(texts[1], "", "4 \(texts)")
    }

    /// #745-5: a photo without a date stays plain.
    func testUndatedPhotoStaysPlain() async throws {
        let (store, profile) = try makeStore()
        let recorder = ExportBakeRecorder()
        let model = makeModel(store: store, profile: profile, library: library(dates: [nil, 7]),
                              startingAt: "p1", bake: recorder)
        let photo = try XCTUnwrap(model.currentPhoto)
        let image = await model.pageImage(for: photo, targetSize: size)
        XCTAssertNotNil(image)
        XCTAssertTrue(recorder.calls.isEmpty, "5 \(recorder.calls.count) bakes")
    }

    // MARK: Page image in two deliveries (#810)

    /// #810-4: the page gets the low-resolution stand-in first, marked with
    /// the photo's own day like the final image that follows; one read of
    /// the library, and no original.
    func testPageGetsTheMarkedStandInThenTheFinalImage() async throws {
        let (store, profile) = try makeStore()
        let recorder = ExportBakeRecorder()
        let lib = library()
        lib.servesLowResolutionFirst = true
        let model = makeModel(store: store, profile: profile, library: lib, bake: recorder)
        let photo = try XCTUnwrap(model.currentPhoto)
        lib.resetCallCounts()
        let read = await model.pageImageUpdates(for: photo, targetSize: size).collected()
        XCTAssertNil(read.error)
        XCTAssertEqual(read.updates.map(\.isFinal), [false, true], "4")
        XCTAssertEqual(recorder.calls.map(\.imageSize), [CGSize(width: 25, height: 38), size], "both are marked")
        XCTAssertTrue(recorder.calls.allSatisfy { $0.text.contains("第 10 天") }, "\(recorder.calls.map(\.text))")
        XCTAssertEqual(lib.displayImageRequests, [.init(id: photo.id, targetSize: size)], "one read per page load")
        XCTAssertEqual(lib.fullImageRequests, [], "the page never reads the original")
    }

    /// #810-5: a page whose photo cannot load throws instead of staying
    /// empty; the other pages still load.
    func testPageReadThrowsWhenThePhotoCannotLoad() async throws {
        let (store, profile) = try makeStore()
        let lib = library()
        let model = makeModel(store: store, profile: profile, library: lib)
        let photo = try XCTUnwrap(model.currentPhoto)
        lib.displayImageFailure = .imageUnavailable
        let failed = await model.pageImageUpdates(for: photo, targetSize: size).collected()
        XCTAssertTrue(failed.updates.isEmpty)
        XCTAssertEqual(failed.error as? RecordAlbumError, .imageUnavailable, "5")
        lib.displayImageFailure = nil
        model.selectedID = "p4"
        let next = try XCTUnwrap(model.currentPhoto)
        let loaded = await model.pageImage(for: next, targetSize: size)
        XCTAssertNotNil(loaded, "5 another page still loads")
    }

    // MARK: Header and overlay (1, 2, 3, 4)

    /// 1: the header reads 第 10 天 and the photo's own date and time.
    func testHeaderShowsDayAndDateOfThePhoto() throws {
        let (store, profile) = try makeStore()
        let model = makeModel(store: store, profile: profile, library: library())
        let photo = try XCTUnwrap(model.currentPhoto)
        XCTAssertEqual(model.title(for: photo), "第 10 天")
        XCTAssertEqual(model.dateLine(for: photo), "2026/1/10 15:07")
    }

    /// #699-1: the page is the library's screen-sized original, untouched:
    /// no day count, date, name or film date stamp is drawn on it, even for a
    /// record with the film date on.
    func testPageImageIsThePlainOriginal() async throws {
        let (store, made) = try makeStore()
        var profile = made
        profile.showFilmDate = true
        try store.updateAndWait(profile)
        let lib = library()
        let model = makeModel(store: store, profile: profile, library: lib)
        let photo = try XCTUnwrap(model.currentPhoto)
        let size = CGSize(width: 200, height: 300)
        let page = await model.pageImage(for: photo, targetSize: size)
        let original = await lib.displayImage(id: photo.id, targetSize: size)
        XCTAssertNotNil(page)
        XCTAssertEqual(page?.pngData(), original?.pngData())
    }

    /// 3: a start date after the photo reads 前 N 天 in the header, the same
    /// as the wall's mark.
    func testStartDateAfterThePhotoReadsBeforeNDays() throws {
        let (store, profile) = try makeStore(start: DateFixture.components(2026, 1, 12))
        let model = makeModel(store: store, profile: profile, library: library())
        let photo = try XCTUnwrap(model.currentPhoto)
        XCTAssertEqual(model.title(for: photo), "前 2 天")
        let wall = PhotoWallModel.dayMarkTexts(creationDate: photo.creationDate, profile: profile, calendar: calendar)
        XCTAssertEqual(model.title(for: photo), wall.texts[0])
    }

    /// #722-8: the header's first line is the wall's first candidate, in full.
    func testTitleIsTheWallsFullText() throws {
        let (store, profile) = try makeStore(start: DateFixture.components(2025, 12, 1))
        var unitProfile = profile
        unitProfile.displayUnits = [.month, .day]
        try store.updateAndWait(unitProfile)
        let model = makeModel(store: store, profile: unitProfile, library: library())
        let photo = try XCTUnwrap(model.currentPhoto)
        let wall = PhotoWallModel.dayMarkTexts(creationDate: photo.creationDate, profile: unitProfile, calendar: calendar)
        XCTAssertEqual(model.title(for: photo), wall.texts[0])
    }

    /// 4: no `creationDate` means 日期不明; the plain photo is still shown.
    func testPhotoWithoutADateShowsThePhoto() async throws {
        let (store, profile) = try makeStore()
        let model = makeModel(store: store, profile: profile, library: library(dates: [nil, 7]),
                              startingAt: "p1")
        let photo = try XCTUnwrap(model.currentPhoto)
        XCTAssertEqual(model.title(for: photo), "日期不明")
        XCTAssertNil(model.dateLine(for: photo))
        let image = await model.pageImage(for: photo, targetSize: CGSize(width: 200, height: 300))
        XCTAssertNotNil(image, "the plain photo is still shown")
    }

    /// The order is the wall's.
    func testPhotosFollowTheWallOrder() throws {
        let (store, profile) = try makeStore()
        let lib = library()
        let model = makeModel(store: store, profile: profile, library: lib)
        let wall = PhotoWallModel(profileID: profile.id, store: store, library: lib, calendar: calendar,
                                  todayText: { _ in "" })
        XCTAssertEqual(model.photos.map(\.id), wall.photoIDs)
    }

    // MARK: Remove (6)

    /// 6: an album photo goes through `removeAsset`, stays in the library,
    /// and the next photo is shown.
    func testRemovingAnAlbumPhotoKeepsItInTheLibrary() async throws {
        let (store, profile) = try makeStore()
        let lib = library()
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p3")
        await model.removeFromRecord()
        XCTAssertFalse(try XCTUnwrap(lib.albums.first).assetIDs.contains("p3"))
        XCTAssertTrue(lib.assets.contains { $0.id == "p3" })
        XCTAssertEqual(model.photos.map(\.id), ["p1", "p2", "p4", "p5"])
        XCTAssertEqual(model.selectedID, "p4")
        XCTAssertFalse(model.shouldDismiss)
    }

    /// 6: a fallback photo loses its id from the record.
    func testRemovingAFallbackPhotoDropsItsID() async throws {
        let (store, profile) = try makeStore(albumIdentifier: nil, fallbackIDs: ["p2", "p4"])
        let lib = library(albumIDs: [])
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p2")
        await model.removeFromRecord()
        XCTAssertEqual(store.profiles.first { $0.id == profile.id }?.fallbackAssetIDs, ["p4"])
        XCTAssertTrue(lib.assets.contains { $0.id == "p2" })
        XCTAssertEqual(model.selectedID, "p4")
    }

    /// 6: a photo in both places leaves both.
    func testRemovingAPhotoInBothLeavesBoth() async throws {
        let (store, profile) = try makeStore(fallbackIDs: ["p3"])
        let lib = library(albumIDs: ["p1", "p3"])
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p3")
        await model.removeFromRecord()
        XCTAssertEqual(try XCTUnwrap(lib.albums.first).assetIDs, ["p1"])
        XCTAssertEqual(store.profiles.first { $0.id == profile.id }?.fallbackAssetIDs, [])
        XCTAssertEqual(model.photos.map(\.id), ["p1"])
    }

    /// The last photo has no next: the viewer goes back to the wall.
    func testRemovingTheLastPhotoGoesBackToTheWall() async throws {
        let (store, profile) = try makeStore()
        let model = makeModel(store: store, profile: profile, library: library(), startingAt: "p5")
        await model.removeFromRecord()
        XCTAssertTrue(model.shouldDismiss)
    }

    /// A failing album change reports and keeps everything.
    func testRemoveFailureKeepsThePhotoAndReports() async throws {
        let (store, profile) = try makeStore()
        let lib = library()
        lib.failure = .failed("壞了")
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p3")
        await model.removeFromRecord()
        XCTAssertEqual(model.errorMessage, "壞了")
        XCTAssertEqual(model.photos.count, 5)
        XCTAssertEqual(model.selectedID, "p3")
        XCTAssertFalse(model.shouldDismiss)
    }

    // MARK: Busy while removing or deleting (#805-7)

    /// #805-7: while the album change waits, 刪除 is busy, 匯出 is off and a
    /// second removal or a deletion is dropped; the end clears it.
    func test_805_7_removingIsBusyUntilItEnds() async throws {
        let (store, profile) = try makeStore()
        let gated = GatedAlbumLibrary(base: library())
        let latch = AlbumCreationLatch()
        gated.onRemoveAssets = { await latch.hold() }
        let model = PhotoDetailModel(profileID: profile.id, startingAt: "p3", store: store, library: gated,
                                     calendar: calendar)
        XCTAssertFalse(model.isRemoving)
        XCTAssertTrue(model.canRemove)
        XCTAssertTrue(model.canStartExport)

        let removing = Task { await model.removeFromRecord() }
        try await latch.waitUntilHolding()
        XCTAssertTrue(model.isRemoving, "7")
        XCTAssertFalse(model.canRemove, "7")
        XCTAssertFalse(model.canStartExport, "7")
        await model.removeFromRecord()
        await model.deletePhoto()
        XCTAssertTrue(gated.base.removeCalls.isEmpty, "7 nothing more started")
        XCTAssertTrue(gated.base.deleteCalls.isEmpty, "7")

        latch.release()
        await removing.value
        XCTAssertFalse(model.isRemoving, "7")
        XCTAssertTrue(model.canRemove, "7")
        XCTAssertEqual(gated.base.removeCalls, [["p3"]], "7 one removal")
        XCTAssertEqual(model.selectedID, "p4", "7")
    }

    /// #805-7: a failed removal and a cancelled deletion both clear it.
    func test_805_7_failureAndCancelClearBusy() async throws {
        let (store, profile) = try makeStore()
        let lib = library()
        lib.failure = .failed("壞了")
        lib.confirmsDeletion = false
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p3")

        await model.removeFromRecord()
        XCTAssertFalse(model.isRemoving, "7")
        XCTAssertEqual(model.errorMessage, "壞了", "7")

        await model.deletePhoto()
        XCTAssertFalse(model.isRemoving, "7")
        XCTAssertTrue(model.canRemove, "7")
        XCTAssertEqual(model.photos.count, 5, "7")
    }

    /// #805-7: 刪除 is busy from the tap through the system confirmation.
    func test_805_7_deletingIsBusyUntilItEnds() async throws {
        let (store, profile) = try makeStore()
        let gated = GatedAlbumLibrary(base: library())
        let latch = AlbumCreationLatch()
        gated.onDeleteAssets = { await latch.hold() }
        let model = PhotoDetailModel(profileID: profile.id, startingAt: "p3", store: store, library: gated,
                                     calendar: calendar)

        let deleting = Task { await model.deletePhoto() }
        try await latch.waitUntilHolding()
        XCTAssertTrue(model.isRemoving, "7")
        XCTAssertFalse(model.canRemove, "7")
        latch.release()
        await deleting.value
        XCTAssertFalse(model.isRemoving, "7")
        XCTAssertEqual(model.photos.count, 4, "7")
    }

    // MARK: Delete (7)

    /// 7: a cancelled system dialog changes nothing.
    func testCancelledDeletionChangesNothing() async throws {
        let (store, profile) = try makeStore()
        let lib = library()
        lib.confirmsDeletion = false
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p3")
        await model.deletePhoto()
        XCTAssertEqual(model.photos.count, 5)
        XCTAssertEqual(model.selectedID, "p3")
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.shouldDismiss)
        XCTAssertEqual(lib.assets.count, 5)
    }

    /// A confirmed deletion removes the photo and moves on.
    func testConfirmedDeletionMovesToTheNextPhoto() async throws {
        let (store, profile) = try makeStore()
        let lib = library()
        let model = makeModel(store: store, profile: profile, library: lib, startingAt: "p3")
        await model.deletePhoto()
        XCTAssertEqual(lib.assets.count, 4)
        XCTAssertEqual(model.selectedID, "p4")
        XCTAssertEqual(model.photos.count, 4)
    }

    // MARK: Export (#679: 2, 3, 4, 6, 7, 9)

    private final class SaveCounter {
        var count = 0
        var result: Result<String, PhotoSaveError> = .success("new")
    }

    private final class Announcements {
        var messages: [String] = []
    }

    private struct ExportRig {
        let model: PhotoDetailModel
        let library: ExportLibrary
        let saves: SaveCounter
        let announced: Announcements
        let scheduled: ScheduledActions
        let recorder: ExportBakeRecorder
    }

    /// A viewer over `ExportLibrary` whose export sheet runs the real
    /// pipeline, counting saves and recording what is baked; toast expiry
    /// runs only when the test says so.
    private func makeExportRig(store: ProfileStore, profile: CameraProfile,
                               photoDay: Int? = 10) -> ExportRig {
        let photo = RecordPhoto(id: "p1", creationDate: photoDay.flatMap { DateFixture.date(2026, 1, $0, hour: 15, minute: 7) })
        let library = ExportLibrary(photos: [photo])
        let saves = SaveCounter()
        let announced = Announcements()
        let scheduled = ScheduledActions()
        let recorder = ExportBakeRecorder()
        let calendar = self.calendar
        let pipeline = PhotoExportPipeline(library: library, calendar: calendar,
                                           bake: { recorder.bake($0, $1, $2, $3, $4, $5, $6, $7) },
                                           save: { _, completion in
                                               saves.count += 1
                                               completion(saves.result)
                                           })
        let model = PhotoDetailModel(profileID: profile.id, startingAt: "p1", store: store, library: library,
                                     calendar: calendar,
                                     makeExport: { photos in
                                         BatchExportModel(photos: photos, profileID: profile.id, store: store,
                                                          library: library, calendar: calendar,
                                                          bake: { image, _, _, _, _, _, _, _ in image },
                                                          resolveFont: { _ in .pingFang },
                                                          export: BatchExportModel.pipelineExport(
                                                              pipeline, resolveFont: { _ in .pingFang }))
                                     },
                                     scheduleAfter: { _, action in scheduled.actions.append(action) })
        model.announce = { announced.messages.append($0) }
        return ExportRig(model: model, library: library, saves: saves, announced: announced,
                         scheduled: scheduled, recorder: recorder)
    }

    private final class ScheduledActions {
        var actions: [() -> Void] = []
    }

    /// 3: 匯出 opens the export sheet over this one photo: 匯出這張照片, its
    /// own note, a plain 匯出 button; nothing is exported yet.
    func testExportOpensTheSingleSheet() throws {
        let (store, profile) = try makeStore()
        let rig = makeExportRig(store: store, profile: profile)
        rig.model.beginExport()

        let sheet = try XCTUnwrap(rig.model.export)
        XCTAssertEqual(sheet.exportable.map(\.id), ["p1"])
        XCTAssertTrue(sheet.isSingle)
        XCTAssertEqual(sheet.previewTitle, "匯出這張照片")
        XCTAssertEqual(sheet.previewNote, "另存一張新照片，原圖不動。")
        XCTAssertEqual(sheet.exportButtonTitle, "匯出")
        XCTAssertFalse(sheet.hidesText)
        XCTAssertEqual(rig.saves.count, 0)
        XCTAssertEqual(rig.library.fullImageCount, 0)
        XCTAssertFalse(rig.model.canStartExport, "one sheet at a time")
        rig.model.beginExport()
        XCTAssertTrue(rig.model.export === sheet)
    }

    /// 4: 匯出 on the sheet saves one new photo with the overlay, closes the
    /// sheet, toasts and announces 已匯出, stays on the same photo; the toast
    /// goes away later.
    func testExportSucceedsWithToastAndStaysOnThePhoto() async throws {
        let (store, profile) = try makeStore()
        let rig = makeExportRig(store: store, profile: profile)
        rig.model.beginExport()
        let sheet = try XCTUnwrap(rig.model.export)
        sheet.start()
        await sheet.waitForRun()

        XCTAssertNil(rig.model.export, "the sheet closed")
        XCTAssertEqual(rig.saves.count, 1)
        XCTAssertEqual(rig.library.fullImageCount, 1)
        XCTAssertEqual(rig.library.addAssetsCount, 0)
        XCTAssertEqual(rig.recorder.calls.count, 1)
        XCTAssertTrue(rig.recorder.calls[0].text.contains("第 10 天"), rig.recorder.calls[0].text)
        XCTAssertEqual(rig.model.toastState?.message, "已匯出")
        XCTAssertEqual(rig.announced.messages, ["已匯出"])
        XCTAssertEqual(rig.model.selectedID, "p1")
        XCTAssertEqual(rig.model.photos.map(\.id), ["p1"], "the original is still there")
        XCTAssertFalse(rig.model.shouldDismiss)
        XCTAssertTrue(rig.model.canStartExport)
        rig.scheduled.actions.forEach { $0() }
        XCTAssertNil(rig.model.toastState)
    }

    /// 9: a refused permission stays on the sheet as a failure with the
    /// permission text; no toast, nothing announced.
    func testPermissionRefusalIsTheSheetsFailure() async throws {
        let (store, profile) = try makeStore()
        let rig = makeExportRig(store: store, profile: profile)
        rig.saves.result = .failure(.permissionDenied)
        rig.model.beginExport()
        let sheet = try XCTUnwrap(rig.model.export)
        sheet.start()
        await sheet.waitForRun()

        XCTAssertTrue(rig.model.export === sheet, "the sheet stays up")
        XCTAssertEqual(sheet.phase, .failed(succeeded: 0, failed: 1))
        XCTAssertEqual(sheet.failureTitle, "已匯出 0 張，1 張失敗")
        XCTAssertEqual(sheet.failureMessage, "新照片沒有存起來。請到「設定」›「DaysCam」›「照片」允許取用後再匯出一次。")
        XCTAssertNil(rig.model.toastState)
        XCTAssertTrue(rig.announced.messages.isEmpty)

        sheet.acknowledgeFailures()
        XCTAssertNil(rig.model.export)
        XCTAssertNil(rig.model.toastState, "好 is not a success")
        XCTAssertTrue(rig.announced.messages.isEmpty)
        XCTAssertEqual(rig.model.selectedID, "p1")
    }

    /// 9: a failed save is the sheet's failure too; 重試失敗的 that saves
    /// then toasts 已匯出.
    func testSaveFailureThenRetry() async throws {
        let (store, profile) = try makeStore()
        let rig = makeExportRig(store: store, profile: profile)
        rig.saves.result = .failure(.saveFailed("disk"))
        rig.model.beginExport()
        let sheet = try XCTUnwrap(rig.model.export)
        sheet.start()
        await sheet.waitForRun()

        XCTAssertEqual(sheet.phase, .failed(succeeded: 0, failed: 1))
        XCTAssertEqual(sheet.failureMessage, "失敗的照片可能還在從 iCloud 下載，或儲存空間不足。")
        XCTAssertNil(rig.model.toastState)

        rig.saves.result = .success("new")
        sheet.retryFailed()
        await sheet.waitForRun()
        XCTAssertNil(rig.model.export)
        XCTAssertEqual(rig.saves.count, 2)
        XCTAssertEqual(rig.model.toastState?.message, "已匯出")
    }

    /// 取消 closes the sheet, exports nothing and says nothing.
    func testCancelExportsNothing() throws {
        let (store, profile) = try makeStore()
        let rig = makeExportRig(store: store, profile: profile)
        rig.model.beginExport()
        try XCTUnwrap(rig.model.export).cancel()

        XCTAssertNil(rig.model.export)
        XCTAssertEqual(rig.saves.count, 0)
        XCTAssertNil(rig.model.toastState)
        XCTAssertTrue(rig.announced.messages.isEmpty)
    }

    /// 6: with 隱藏文字 the bake gets no text and no film date stamp, even
    /// with the record's film date on (2026-12-01).
    func testHiddenTextBakesNoTextAndNoFilmDate() async throws {
        try await assertHiddenTextExport(showsFilmDate: true)
    }

    /// 6: …and no film date stamp while the record has it off.
    func testHiddenTextBakesNoTextAndNoFilmDateWhenOff() async throws {
        try await assertHiddenTextExport(showsFilmDate: false)
    }

    private func assertHiddenTextExport(showsFilmDate: Bool, file: StaticString = #filePath,
                                        line: UInt = #line) async throws {
        let (store, created) = try makeStore()
        var profile = created
        profile.showFilmDate = showsFilmDate
        try store.updateAndWait(profile)
        let rig = makeExportRig(store: store, profile: profile)
        rig.model.beginExport()
        let sheet = try XCTUnwrap(rig.model.export)
        sheet.toggleHidesText()
        XCTAssertTrue(sheet.hidesText, file: file, line: line)
        XCTAssertNil(sheet.overlayText(for: try XCTUnwrap(sheet.previewPhoto)), "the preview has no text",
                     file: file, line: line)
        sheet.start()
        await sheet.waitForRun()

        XCTAssertEqual(rig.recorder.calls.count, 1, file: file, line: line)
        let call = try XCTUnwrap(rig.recorder.calls.first)
        XCTAssertEqual(call.text, "", "no day count, date or name", file: file, line: line)
        XCTAssertNil(call.filmDate, "隱藏文字 hides the film date too (film date \(showsFilmDate))",
                     file: file, line: line)
        XCTAssertEqual(rig.saves.count, 1, file: file, line: line)
        XCTAssertEqual(rig.model.toastState?.message, "已匯出", file: file, line: line)
    }

    /// 7: 隱藏文字 is never written to the record, and the next sheet shows
    /// the text again.
    func testHiddenTextIsNotKeptInTheRecord() async throws {
        let (store, profile) = try makeStore()
        let before = try XCTUnwrap(store.profiles.first { $0.id == profile.id })
        let rig = makeExportRig(store: store, profile: profile)
        rig.model.beginExport()
        let sheet = try XCTUnwrap(rig.model.export)
        sheet.toggleHidesText()
        sheet.start()
        await sheet.waitForRun()

        XCTAssertEqual(store.profiles.first { $0.id == profile.id }, before)
        rig.model.beginExport()
        let again = try XCTUnwrap(rig.model.export)
        XCTAssertFalse(again.hidesText)
        XCTAssertNotNil(again.overlayText(for: try XCTUnwrap(again.previewPhoto)))
    }

    /// 2: a photo without a date cannot open the sheet.
    func testPhotoWithoutDateCannotStartAnExport() throws {
        let (store, profile) = try makeStore()
        let rig = makeExportRig(store: store, profile: profile, photoDay: nil)
        XCTAssertFalse(rig.model.canStartExport)
        rig.model.beginExport()
        XCTAssertNil(rig.model.export)
        XCTAssertEqual(rig.library.fullImageCount, 0)
    }

    // MARK: Wording (#647: 12)

    /// 12: removing without the 「照片」 permission says so.
    func testRemovePermissionMessage() {
        XCTAssertEqual(PhotoDetailModel.message(for: .permissionDenied), "需要「照片」權限才能從相簿移除。")
    }
}
