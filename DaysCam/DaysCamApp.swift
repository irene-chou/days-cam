import SwiftUI

@main
struct DaysCamApp: App {
    @StateObject private var recordListModel: RecordListModel
    /// Fonts and the export page's style editors, for the app's lifetime: a
    /// font still downloading for a record lands whatever screen is up.
    private let styleCenter: StyleEditingCenter
    /// Builds the camera of a record each time it opens from the photo wall
    /// (#621). One `CameraService` serves every camera, so a switched lens
    /// or a granted permission survives closing and reopening it; the
    /// camera's own model stops the session when it closes.
    private let makeCameraModel: @MainActor (UUID) -> CameraScreenModel

    init() {
        Self.applyUITestCaptureRatio()
        let profileStore = Self.makeProfileStore()
        let library = Self.makeRecordAlbumLibrary(for: profileStore)
        styleCenter = StyleEditingCenter(profileStore: profileStore,
                                         fontLibrary: Self.uiTestFontLibrary ?? FontLibrary())
        // One queue for camera saves, "加入照片" and album creation (#651).
        let recordListModel = RecordListModel(store: profileStore, library: library,
                                              saveCoordinator: CaptureSaveCoordinator(),
                                              exportSave: Self.exportSave)
        makeCameraModel = Self.cameraModelFactory(profileStore: profileStore, library: library,
                                                  listModel: recordListModel)
        _recordListModel = StateObject(wrappedValue: recordListModel)
    }

    var body: some Scene {
        WindowGroup {
            RecordListView(model: recordListModel,
                           styleCenter: styleCenter,
                           makeCameraModel: makeCameraModel,
                           opensFirstRecordAtLaunch: Self.opensFirstRecordAtLaunch)
        }
    }

    /// Debug UI tests pass `-UITestOpenFirstRecord` to enter the first
    /// record's photo wall at launch instead of stopping on the list (#617,
    /// #618); they tap `wallCameraButton` to reach the camera. Debug builds
    /// only.
    private static var opensFirstRecordAtLaunch: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-UITestOpenFirstRecord") || arguments.contains("-UITestOpenExport")
        #else
        return false
        #endif
    }

    /// The photo library behind the list. Debug UI tests with
    /// `-UITestRecordPhotos <n>` get an in-memory one holding an album
    /// "測試相簿" with all `n` photos; `-UITestBindAlbum` (and
    /// `-UITestOpenExport`, #620) also binds every record to it.
    /// `-UITestUndatedPhotos <k>` takes the date off the oldest `k` (#650).
    /// `-UITestFallbackPhotos <k>` keeps the newest `k` out of the album and
    /// on the last used record's `fallbackAssetIDs`, as if taken under
    /// limited access (#680). `-UITestAddPhotosPick <n>` adds `n` photos
    /// outside the album for 加入照片 to pick, and `-UITestAddPhotosDelay
    /// <seconds>` holds that add open (#805). `-UITestImageDelay <seconds>`,
    /// `-UITestImageLowResFirst` and `-UITestImageFailure` hold, stage and
    /// fail the images read for the screen (#810).
    private static func makeRecordAlbumLibrary(for profileStore: ProfileStore) -> any RecordAlbumLibrary {
        #if DEBUG
        if let fake = FakeRecordAlbumLibrary.forUITests() {
            let arguments = ProcessInfo.processInfo.arguments
            var assets = fake.assets
            if let index = arguments.firstIndex(of: "-UITestUndatedPhotos"), arguments.indices.contains(index + 1),
               let undated = Int(arguments[index + 1]) {
                for offset in assets.indices.prefix(undated) { assets[offset].creationDate = nil }
            }
            var fallbackIDs: [String] = []
            if let index = arguments.firstIndex(of: "-UITestFallbackPhotos"), arguments.indices.contains(index + 1),
               let count = Int(arguments[index + 1]) {
                fallbackIDs = assets.suffix(count).map(\.id)
            }
            let album = FakeRecordAlbumLibrary.Album(id: "uitest-album", title: "測試相簿",
                                                     assetIDs: assets.map(\.id).filter { !fallbackIDs.contains($0) })
            let library = FakeRecordAlbumLibrary(status: fake.status, assets: assets, albums: [album])
            library.albumListDelay = fake.albumListDelay
            library.displayImageDelay = fake.displayImageDelay
            library.servesLowResolutionFirst = fake.servesLowResolutionFirst
            library.displayImageFailure = fake.displayImageFailure
            for id in UITestAddPhotos.pickedIDs() ?? [] {
                library.addAsset(FakeRecordAlbumLibrary.Asset(id: id, creationDate: DayCountCalculator().now()))
            }
            let addDelay = UITestAddPhotos.delay()
            if addDelay > 0 {
                library.onAddAssets = { try? await Task.sleep(nanoseconds: UInt64(addDelay * 1_000_000_000)) }
            }
            if arguments.contains("-UITestBindAlbum") || arguments.contains("-UITestOpenExport") {
                for var profile in profileStore.profiles {
                    profile.albumIdentifier = album.id
                    _ = try? profileStore.update(profile)
                }
            }
            if !fallbackIDs.isEmpty, let lastUsed = profileStore.lastUsedProfileID,
               var profile = profileStore.profiles.first(where: { $0.id == lastUsed }) {
                profile.fallbackAssetIDs = PhotoWallModel.appendingNew(fallbackIDs, to: profile.fallbackAssetIDs)
                _ = try? profileStore.update(profile)
            }
            // Limited access shows only a record's fallback ids (#640): the
            // generated photos belong to the last used record, as after the
            // legacy migration.
            if fake.status == .limited,
               let lastUsed = profileStore.lastUsedProfileID,
               var profile = profileStore.profiles.first(where: { $0.id == lastUsed }) {
                profile.fallbackAssetIDs = PhotoWallModel.appendingNew(fake.assets.map(\.id), to: profile.fallbackAssetIDs)
                _ = try? profileStore.update(profile)
            }
            return library
        }
        // Entering a record asks for photo access; an empty in-memory library
        // keeps that system alert out of the tests that only want the camera.
        if ProcessInfo.processInfo.arguments.contains("-UITestOpenFirstRecord") {
            return FakeRecordAlbumLibrary()
        }
        #endif
        return SystemRecordAlbumLibrary()
    }

    /// Where an exported photo is saved: 「最近項目」 only (PRD 2.0 FR-19.9).
    /// Debug UI tests with the in-memory library (`-UITestRecordPhotos`)
    /// pretend the save worked, so no system permission alert comes up (#620).
    /// For the batch export (#650), `-UITestExportDelay <seconds>` slows each
    /// save and `-UITestExportFailures <n,m>` fails the n-th and m-th saves.
    private static var exportSave: PhotoExportPipeline.Save {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-UITestRecordPhotos") {
            func value(after flag: String) -> String? {
                guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
                return arguments[index + 1]
            }
            let delay = value(after: "-UITestExportDelay").flatMap(Double.init) ?? 0
            let failing = Set((value(after: "-UITestExportFailures") ?? "").split(separator: ",").compactMap { Int($0) })
            var count = 0
            return { _, completion in
                count += 1
                let fails = failing.contains(count)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    completion(fails ? .failure(.saveFailed("uitest")) : .success("uitest-export"))
                }
            }
        }
        #endif
        return { image, completion in PhotoSaver().saveToRecentsOnly(image, completion: completion) }
    }

    /// Whether a fresh install starts with 我的相簿. Release starts with an empty
    /// list that guides the user to 「＋」 (#763); the existing UI tests keep the
    /// old seed with `-UITestSkipOnboarding`, Debug only.
    private static var seedsFreshInstall: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-UITestSkipOnboarding")
        #else
        return false
        #endif
    }

    /// Builds the one `ProfileStore` shared by the list and the camera.
    ///
    /// `ProfileStore.load()` runs here, before the first frame: a fresh
    /// install seeds one default profile only when `seedsFreshInstall`, an existing install applies
    /// `lastUsedProfileID` (falling back to the first profile when it no
    /// longer exists). The app lands on the 紀錄 list (PRD 2.0 FR-16).
    private static func makeProfileStore() -> ProfileStore {
        let profileStore = ProfileStore(directory: uiTestProfileDirectory, seedsFreshInstall: seedsFreshInstall)
        profileStore.load()
        applyUITestSeedStartDate(to: profileStore)
        applyUITestSecondRecord(to: profileStore)
        applyUITestOverlay(to: profileStore)
        applyUITestFilmDate(to: profileStore)
        applyUITestDisplayUnits(to: profileStore)
        applyUITestCustomStyle(to: profileStore)
        return profileStore
    }

    /// Builds the camera for record `id` over the one `CameraService`.
    ///
    /// Opening the camera makes the record the last opened one (PRD 2.0
    /// §4.2). The corner button shows the newest photo of whichever record
    /// the camera's switcher has selected (#655). A save
    /// that fails after the camera closed, and a failed write of the record,
    /// are shown by the 紀錄 list, which outlives every camera.
    private static func cameraModelFactory(profileStore: ProfileStore,
                                           library: any RecordAlbumLibrary,
                                           listModel: RecordListModel) -> @MainActor (UUID) -> CameraScreenModel {
        let cameraService = CameraService()
        // One count and one save queue for every camera opened, so closing
        // and reopening cannot pass the in-flight limit or create a second
        // album for a record (#636 review). The list's album creation and
        // "加入照片" share it (#651).
        let saveCoordinator = listModel.saveCoordinator
        let save = cameraSave(library: library)
        return { id in
            profileStore.select(id: id)
            return CameraScreenModel(
                cameraService: cameraService,
                profileStore: profileStore,
                profileID: id,
                saveCoordinator: saveCoordinator,
                save: save,
                loadLatestPhoto: { recordID in
                    guard let profile = profileStore.profiles.first(where: { $0.id == recordID }),
                          let newest = library.photos(albumIdentifier: profile.albumIdentifier,
                                                      fallbackIDs: profile.fallbackAssetIDs).last else { return nil }
                    return await library.thumbnail(id: newest.id, targetSize: CGSize(width: 200, height: 200))
                },
                reportFailureAfterClose: { [weak listModel] error, count in
                    listModel?.reportCaptureFailure(error, count: count)
                },
                reportRecordWriteFailure: { [weak listModel] error in listModel?.lastError = error },
                captureRotationAngleOverride: uiTestCaptureRotationAngle)
        }
    }

    /// Where a camera photo is saved: the record's album (PRD 2.0 FR-20.4).
    /// Debug UI tests with the in-memory library (`-UITestRecordPhotos`)
    /// add it to that library instead, dated `DAYSCAM_FAKE_TODAY`, so the
    /// wall shows it without touching the real one (#621).
    private static func cameraSave(library: any RecordAlbumLibrary) -> CameraScreenModel.Save {
        #if DEBUG
        if let fake = library as? FakeRecordAlbumLibrary,
           ProcessInfo.processInfo.arguments.contains("-UITestRecordPhotos") {
            var count = 0
            return { _, albumIdentifier, albumTitle, completion in
                count += 1
                let id = "uitest-capture-\(count)"
                fake.addAsset(FakeRecordAlbumLibrary.Asset(id: id, creationDate: DayCountCalculator().now()))
                Task { @MainActor in
                    if fake.status == .authorized,
                       let album = try? await fake.addAssets([id], albumIdentifier: albumIdentifier, albumTitle: albumTitle) {
                        completion(.success(RecordSaveOutcome(assetID: id, albumID: album)))
                    } else {
                        completion(.success(RecordSaveOutcome(assetID: id, albumID: nil)))
                    }
                }
            }
        }
        #endif
        return { image, albumIdentifier, albumTitle, completion in
            PhotoSaver().saveToRecordAlbum(image, albumIdentifier: albumIdentifier,
                                           albumTitle: albumTitle, completion: completion)
        }
    }

    /// UI tests pass `-UITestCaptureRotationAngle <0|90|180|270>` to pretend
    /// the phone is held that way (#572). Debug builds only.
    private static var uiTestCaptureRotationAngle: CGFloat? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-UITestCaptureRotationAngle"),
              arguments.indices.contains(flag + 1),
              let angle = Double(arguments[flag + 1]) else { return nil }
        return CGFloat(angle)
        #else
        return nil
        #endif
    }

    /// UI tests pass `-UITestSeedStartDate <yyyy-MM-dd>` with
    /// `-UITestFreshProfiles` to start the seeded record on that day instead
    /// of today (`DAYSCAM_FAKE_TODAY`), so one launch gives "started
    /// 2026-01-01, today 2026-01-10" (#825). Debug builds only.
    private static func applyUITestSeedStartDate(to profileStore: ProfileStore) {
        #if DEBUG
        guard let directory = uiTestProfileDirectory else { return }
        seedUITestStartDate(in: profileStore, directory: directory, arguments: ProcessInfo.processInfo.arguments)
        #endif
    }

    #if DEBUG
    /// Marker left in a UI test profile directory once
    /// `-UITestSeedStartDate` has been applied there.
    static let uiTestSeedStartDateMarker = ".uitest-seed-start-date-applied"

    /// Sets the start date of what `profileStore` holds to the day given by
    /// `-UITestSeedStartDate` in `arguments`. Only the first launch on
    /// `directory` does it: a marker file keeps a relaunch from undoing a
    /// start date the test changed afterwards. A missing or malformed date
    /// does nothing and leaves no marker.
    static func seedUITestStartDate(in profileStore: ProfileStore, directory: URL, arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "-UITestSeedStartDate"),
              arguments.indices.contains(flag + 1),
              let startDate = uiTestStartDate(arguments[flag + 1]) else { return }
        let marker = directory.appendingPathComponent(uiTestSeedStartDateMarker)
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        for var profile in profileStore.profiles {
            profile.startDate = startDate
            _ = try? profileStore.updateAndWait(profile)
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: marker.path, contents: nil)
    }

    /// Parses `yyyy-MM-dd` into year/month/day components; nil unless it is
    /// exactly that shape and names a real day.
    static func uiTestStartDate(_ raw: String) -> DateComponents? {
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        let calendar = Calendar(identifier: .gregorian)
        guard let resolved = calendar.date(from: components) else { return nil }
        let roundTripped = calendar.dateComponents([.year, .month, .day], from: resolved)
        guard roundTripped.year == year, roundTripped.month == month, roundTripped.day == day else { return nil }
        return components
    }
    #endif

    /// UI tests pass `-UITestSecondRecord <name>` to add a second record of
    /// that name, starting the same day as the first, when there is only
    /// one, for the camera's record switcher (#655). `-UITestRecordCount <n>`
    /// with it keeps adding records 「<name> 3」… until there are `n`.
    /// Debug builds only.
    private static func applyUITestSecondRecord(to profileStore: ProfileStore) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-UITestSecondRecord"),
              arguments.indices.contains(flag + 1),
              profileStore.profiles.count == 1,
              let first = profileStore.profiles.first else { return }
        let name = arguments[flag + 1]
        _ = try? profileStore.add(CameraProfile(name: name, startDate: first.startDate))
        guard let countFlag = arguments.firstIndex(of: "-UITestRecordCount"),
              arguments.indices.contains(countFlag + 1),
              let count = Int(arguments[countFlag + 1]) else { return }
        while profileStore.profiles.count < min(count, ProfileStore.profileLimit) {
            let added = try? profileStore.add(CameraProfile(name: "\(name) \(profileStore.profiles.count + 1)",
                                                            startDate: first.startDate))
            if added == nil { break }
        }
        #endif
    }

    /// A fresh install's record starts with 疊字 off (#718), but most UI tests
    /// look at the text, so with `-UITestFreshProfiles` the first launch on a
    /// profile directory turns it on for what is there, unless the test passes
    /// `-UITestOverlayOff` to see the real default. A marker file keeps a
    /// relaunch from undoing what the test set afterwards. Debug builds only.
    private static func applyUITestOverlay(to profileStore: ProfileStore) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let directory = uiTestProfileDirectory, !arguments.contains("-UITestOverlayOff") else { return }
        let marker = directory.appendingPathComponent(".uitest-overlay-applied")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        for var profile in profileStore.profiles where !profile.showOverlay {
            profile.showOverlay = true
            _ = try? profileStore.updateAndWait(profile)
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        #endif
    }

    /// UI tests pass `-UITestFilmDate <corner>` (a `FilmDateCorner` raw value)
    /// to turn the film date on in that corner for every saved profile, the
    /// stand-in for the panel switch of TASK-152 (TASK-153). Debug builds only.
    private static func applyUITestFilmDate(to profileStore: ProfileStore) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-UITestFilmDate"),
              arguments.indices.contains(flag + 1),
              let corner = FilmDateCorner(rawValue: arguments[flag + 1]) else { return }
        for var profile in profileStore.profiles {
            profile.showFilmDate = true
            profile.filmDateCorner = corner
            _ = try? profileStore.update(profile)
        }
        #endif
    }

    /// UI tests pass `-UITestDisplayUnits <csv>` (`DisplayUnit` raw values such
    /// as `month,day`) to check those units for every saved profile, the
    /// stand-in for the panel's unit switches (#722). Debug builds only.
    private static func applyUITestDisplayUnits(to profileStore: ProfileStore) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-UITestDisplayUnits"),
              arguments.indices.contains(flag + 1) else { return }
        let units = Set(arguments[flag + 1].split(separator: ",").compactMap { DisplayUnit(rawValue: String($0)) })
        guard !units.isEmpty else { return }
        for var profile in profileStore.profiles {
            profile.displayUnits = units
            _ = try? profileStore.update(profile)
        }
        #endif
    }

    /// UI tests pass `-UITestCustomStyle` to give every saved profile a style
    /// that matches none of the ten looks (stroke width 4), as an old 0.2
    /// profile can have, for the 自訂 capsule (#678-7). Debug builds only.
    private static func applyUITestCustomStyle(to profileStore: ProfileStore) {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-UITestCustomStyle") else { return }
        for var profile in profileStore.profiles {
            profile.style.strokeWidth = 4
            _ = try? profileStore.update(profile)
        }
        #endif
    }

    /// Debug builds only: a stand-in font library for UI tests (TASK-150).
    private static var uiTestFontLibrary: (any FontShellControlling)? {
        #if DEBUG
        return UITestFontLibrary.fromLaunchArguments(ProcessInfo.processInfo.arguments)
        #else
        return nil
        #endif
    }

    /// Debug UI tests start the camera at 3:4, since the ratio is remembered
    /// across launches (#712); `-UITestCaptureRatio <raw value>` starts it at
    /// another ratio and `-UITestKeepCaptureRatio` keeps what is stored (to
    /// check it survives a relaunch).
    private static func applyUITestCaptureRatio() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains(where: { $0.hasPrefix("-UITest") }),
              !arguments.contains("-UITestKeepCaptureRatio") else { return }
        var ratio = CaptureAspectRatio.threeByFour
        if let flag = arguments.firstIndex(of: "-UITestCaptureRatio"), arguments.indices.contains(flag + 1),
           let requested = CaptureAspectRatio(rawValue: arguments[flag + 1]) {
            ratio = requested
        }
        CaptureSettingsStore().setAspectRatio(ratio)
        #endif
    }

    /// UI tests pass `-UITestFreshProfiles <name>` to start from an empty
    /// profile directory instead of the app's saved one (TASK-70). The same
    /// name reaches the same directory, so a test can relaunch and find its
    /// profile; different names stay apart. Debug builds only.
    private static var uiTestProfileDirectory: URL? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-UITestFreshProfiles"),
              arguments.indices.contains(flag + 1) else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("DaysCamUITest-\(arguments[flag + 1])", isDirectory: true)
        #else
        return nil
        #endif
    }
}
