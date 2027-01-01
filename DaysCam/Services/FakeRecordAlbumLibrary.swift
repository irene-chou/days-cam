#if DEBUG
import Photos
import UIKit

/// In-memory `RecordAlbumLibrary` for unit and UI tests: albums and photos
/// live in arrays, the authorization status and failures are settable. It
/// shares `RecordAlbumLogic` with the system implementation.
@MainActor
final class FakeRecordAlbumLibrary: RecordAlbumLibrary {
    struct Asset: Equatable {
        let id: String
        var mediaType: PHAssetMediaType = .image
        var creationDate: Date?
        /// Width over height of the images served for this asset; `nil`
        /// fills whatever size is asked for.
        var aspectRatio: CGFloat?
    }

    struct Album: Equatable {
        let id: String
        var title: String
        var assetIDs: [String]
    }

    /// One `thumbnail`, `displayImage` or `displayImageUpdates` call.
    struct ImageRequest: Equatable {
        let id: String
        let targetSize: CGSize
    }

    /// One `startCaching` call.
    struct CachingRequest: Equatable {
        let ids: [String]
        let targetSize: CGSize
    }

    var status: PHAuthorizationStatus
    /// What `requestReadWriteAccess` answers when the status is undecided.
    var grants: PHAuthorizationStatus = .authorized
    private(set) var assets: [Asset]
    private(set) var albums: [Album]
    /// Under `.limited`, only these assets are visible; `nil` means all.
    var visibleIDs: Set<String>?
    /// Non-nil makes `addAssets`, `removeAssets` and `fullImage` throw it.
    var failure: RecordAlbumError?
    /// Result of `deleteAssets` (`false` = the user cancelled the dialog).
    var confirmsDeletion = true
    /// The ids of each `removeAssets` call, in order.
    private(set) var removeCalls: [[String]] = []
    /// The ids of each `deleteAssets` call, in order.
    private(set) var deleteCalls: [[String]] = []
    /// How many times an album's contents were read (limited access must not).
    private(set) var albumReadCount = 0
    /// How many times `photos` was called from outside; the read inside
    /// `photoCount` is not one.
    private(set) var photosCalls = 0
    /// How many times `userAlbums` was called, directly or through
    /// `loadUserAlbums` and `albumTitle`.
    private(set) var userAlbumsCalls = 0
    /// How many times `assetIDs` was called.
    private(set) var assetIDsCalls = 0
    /// The `thumbnail` calls, in order.
    private(set) var thumbnailRequests: [ImageRequest] = []
    /// The `displayImage` and `displayImageUpdates` calls, in order.
    private(set) var displayImageRequests: [ImageRequest] = []
    /// The ids of the `fullImage` calls, in order, failed calls included.
    private(set) var fullImageRequests: [String] = []
    /// The `startCaching` calls, in order.
    private(set) var cachingRequests: [CachingRequest] = []
    private let changeSubscribers = ChangeSubscribers()
    /// How many `changes()` streams are still subscribed.
    var changeSubscriberCount: Int { changeSubscribers.count }
    /// How many times access was requested (launch and foreground must not).
    private(set) var accessRequestCount = 0
    /// Titles passed to `createAlbum`, in call order, failed calls included.
    private(set) var createdAlbumTitles: [String] = []
    /// Non-nil makes `createAlbum` throw it.
    var createAlbumFailure: RecordAlbumError?
    /// Awaited inside `createAlbum` before it finishes: lets a test change
    /// the store, or hold the creation open, while an album is being made.
    var onCreateAlbum: (@MainActor () async -> Void)?
    /// Awaited inside `addAssets` before it changes anything: lets a test
    /// hold the write open, or never answer, like a stuck PhotoKit call.
    var onAddAssets: (@MainActor () async -> Void)?
    /// Seconds `loadUserAlbums` waits before answering, to hold the album
    /// picker's loading state open (`-UITestAlbumListDelay`, #764).
    var albumListDelay: TimeInterval = 0
    /// Seconds `displayImageUpdates` waits before its final image or its
    /// failure, to hold a screen's loading state open (`-UITestImageDelay`,
    /// #810). `displayImage`, `thumbnail` and `fullImage` do not wait.
    var displayImageDelay: TimeInterval = 0
    /// Makes `displayImageUpdates` deliver a low-resolution stand-in at once,
    /// before the final image (`-UITestImageLowResFirst`, #810).
    var servesLowResolutionFirst = false
    /// Non-nil makes `displayImageUpdates` end by throwing it instead of
    /// delivering the final image (`-UITestImageFailure`, #810).
    var displayImageFailure: RecordAlbumError?
    /// Awaited inside `displayImageUpdates` before the final image or the
    /// failure: lets a test hold a read open.
    var onDisplayImage: (@MainActor () async -> Void)?
    /// How many times smaller each side of the low-resolution stand-in is.
    static let lowResolutionDivisor: CGFloat = 8
    private var nextID = 1

    init(status: PHAuthorizationStatus = .authorized, assets: [Asset] = [], albums: [Album] = []) {
        self.status = status
        self.assets = assets
        self.albums = albums
    }

    // MARK: Test setup

    func addAsset(_ asset: Asset) { assets.append(asset) }
    func removeFromLibrary(_ id: String) {
        assets.removeAll { $0.id == id }
        for index in albums.indices { albums[index].assetIDs.removeAll { $0 == id } }
    }

    /// Sends one change to every live `changes()` stream.
    func fireChange() { changeSubscribers.fire() }

    /// Zeroes the read, image and caching records. `removeCalls`,
    /// `deleteCalls`, `accessRequestCount` and `createdAlbumTitles` stay.
    func resetCallCounts() {
        albumReadCount = 0
        photoCountCalls = 0
        photosCalls = 0
        userAlbumsCalls = 0
        assetIDsCalls = 0
        thumbnailRequests = []
        displayImageRequests = []
        fullImageRequests = []
        cachingRequests = []
    }

    // MARK: RecordAlbumLibrary

    func authorizationStatus() -> PHAuthorizationStatus { status }

    func requestReadWriteAccess() async -> PHAuthorizationStatus {
        accessRequestCount += 1
        if status == .notDetermined { status = grants }
        return status
    }

    /// The assets by id, built once per read so a large library is not
    /// searched once per photo.
    private func assetsByID() -> [String: Asset] {
        Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func visibleImage(_ id: String, in index: [String: Asset]) -> RecordPhoto? {
        guard let asset = index[id], asset.mediaType == .image else { return nil }
        if status == .limited, let visibleIDs, !visibleIDs.contains(id) { return nil }
        return RecordPhoto(id: id, creationDate: asset.creationDate)
    }

    func photos(albumIdentifier: String?, fallbackIDs: [String]) -> [RecordPhoto] {
        photosCalls += 1
        return readPhotos(albumIdentifier: albumIdentifier, fallbackIDs: fallbackIDs)
    }

    /// `photos` without counting the call, shared with `photoCount`.
    private func readPhotos(albumIdentifier: String?, fallbackIDs: [String]) -> [RecordPhoto] {
        let index = assetsByID()
        let primary: [RecordPhoto]
        switch RecordReadMode(status: status) {
        case .none:
            return []
        case .album:
            albumReadCount += 1
            let ids = albums.first { $0.id == albumIdentifier }?.assetIDs ?? []
            primary = ids.compactMap { visibleImage($0, in: index) }
        case .fallbackOnly:
            primary = []
        }
        return RecordAlbumLogic.merge(primary, fallbackIDs.compactMap { visibleImage($0, in: index) })
    }

    /// How many times `photoCount` was asked, for tests of caching.
    private(set) var photoCountCalls = 0

    func photoCount(albumIdentifier: String?, fallbackIDs: [String]) -> Int? {
        photoCountCalls += 1
        guard RecordReadMode(status: status) != .none else { return nil }
        return readPhotos(albumIdentifier: albumIdentifier, fallbackIDs: fallbackIDs).count
    }

    func userAlbums() -> [AlbumSummary] {
        userAlbumsCalls += 1
        guard status == .authorized else { return [] }
        let index = assetsByID()
        return albums.map { album in
            AlbumSummary(id: album.id, title: album.title,
                         photoCount: album.assetIDs.compactMap { visibleImage($0, in: index) }.count)
        }
    }

    func loadUserAlbums() async -> [AlbumSummary] {
        if albumListDelay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(albumListDelay * 1_000_000_000))
        }
        return userAlbums()
    }

    func assetIDs(inAlbum albumIdentifier: String) -> Set<String> {
        assetIDsCalls += 1
        guard status == .authorized else { return [] }
        albumReadCount += 1
        return Set(albums.first { $0.id == albumIdentifier }?.assetIDs ?? [])
    }

    func addAssets(_ ids: [String], albumIdentifier: String?, albumTitle: String) async throws -> String {
        await onAddAssets?()
        if let failure { throw failure }
        guard status == .authorized else { throw RecordAlbumError.permissionDenied }
        guard ids.allSatisfy({ id in assets.contains { $0.id == id } }) else { throw RecordAlbumError.notFound }
        if let index = albums.firstIndex(where: { $0.id == albumIdentifier }) {
            for id in ids where !albums[index].assetIDs.contains(id) { albums[index].assetIDs.append(id) }
            return albums[index].id
        }
        let id = "fake-album-\(nextID)"
        nextID += 1
        albums.append(Album(id: id, title: albumTitle, assetIDs: ids))
        return id
    }

    func createAlbum(title: String) async throws -> String {
        createdAlbumTitles.append(title)
        // Suspends like the real change block, so overlapping callers interleave.
        await Task.yield()
        await onCreateAlbum?()
        if let createAlbumFailure { throw createAlbumFailure }
        guard status == .authorized else { throw RecordAlbumError.permissionDenied }
        let id = "fake-album-\(nextID)"
        nextID += 1
        albums.append(Album(id: id, title: title, assetIDs: []))
        return id
    }

    func removeAssets(_ ids: [String], fromAlbum albumIdentifier: String) async throws {
        removeCalls.append(ids)
        if let failure { throw failure }
        guard let index = albums.firstIndex(where: { $0.id == albumIdentifier }) else { throw RecordAlbumError.notFound }
        albums[index].assetIDs.removeAll { ids.contains($0) }
    }

    func deleteAssets(_ ids: [String]) async -> Bool {
        deleteCalls.append(ids)
        guard confirmsDeletion else { return false }
        ids.forEach(removeFromLibrary)
        return true
    }

    /// A new stream per call that only ends when its consumer cancels; yields
    /// on `fireChange()`, buffered like the system implementation.
    func changes() -> AsyncStream<Void> {
        let subscribers = changeSubscribers
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let key = subscribers.add(continuation)
            continuation.onTermination = { _ in subscribers.remove(key) }
        }
    }

    func startCaching(ids: [String], targetSize: CGSize) {
        cachingRequests.append(CachingRequest(ids: ids, targetSize: targetSize))
    }

    func thumbnail(id: String, targetSize: CGSize) async -> UIImage? {
        thumbnailRequests.append(ImageRequest(id: id, targetSize: targetSize))
        return Self.solidImage(for: id, size: targetSize)
    }

    func displayImage(id: String, targetSize: CGSize) async -> UIImage? {
        displayImageRequests.append(ImageRequest(id: id, targetSize: targetSize))
        return Self.solidImage(for: id, size: displaySize(id: id, targetSize: targetSize))
    }

    /// The pixels of the display image of `id` asked for at `targetSize`.
    private func displaySize(id: String, targetSize: CGSize) -> CGSize {
        guard let ratio = assets.first(where: { $0.id == id })?.aspectRatio, ratio > 0 else { return targetSize }
        // Aspect-fit inside the target, like `PHImageManager` does.
        return ratio >= targetSize.width / max(targetSize.height, 1)
            ? CGSize(width: targetSize.width, height: targetSize.width / ratio)
            : CGSize(width: targetSize.height * ratio, height: targetSize.height)
    }

    /// The final image is `displayImage`'s. With `servesLowResolutionFirst`
    /// a stand-in an eighth the size on each side comes first, at once;
    /// `displayImageDelay` and `onDisplayImage` hold back what follows, and
    /// `displayImageFailure` replaces the final image.
    func displayImageUpdates(id: String, targetSize: CGSize) -> AsyncThrowingStream<DisplayImageUpdate, Error> {
        displayImageRequests.append(ImageRequest(id: id, targetSize: targetSize))
        let size = displaySize(id: id, targetSize: targetSize)
        let divisor = Self.lowResolutionDivisor
        let lowResolution = servesLowResolutionFirst && size.width > 0 && size.height > 0
            ? Self.solidImage(for: id, size: CGSize(width: max(1, (size.width / divisor).rounded()),
                                                    height: max(1, (size.height / divisor).rounded())))
            : nil
        let delay = displayImageDelay
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                if let lowResolution {
                    continuation.yield(DisplayImageUpdate(image: lowResolution, isFinal: false))
                }
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
                await self?.onDisplayImage?()
                if Task.isCancelled {
                    continuation.finish(throwing: CancellationError())
                } else if let failure = self?.displayImageFailure {
                    continuation.finish(throwing: failure)
                } else if let image = FakeRecordAlbumLibrary.solidImage(for: id, size: size) {
                    continuation.yield(DisplayImageUpdate(image: image, isFinal: true))
                    continuation.finish()
                } else {
                    continuation.finish(throwing: RecordAlbumError.imageUnavailable)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func fullImage(id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage {
        fullImageRequests.append(id)
        if let failure { throw failure }
        progress(1)
        guard let image = Self.solidImage(for: id, size: CGSize(width: 64, height: 64)) else {
            throw RecordAlbumError.imageUnavailable
        }
        return image
    }

    private static func solidImage(for id: String, size: CGSize) -> UIImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let hue = CGFloat(abs(id.hashValue) % 360) / 360
        // `size` is in pixels, as `PHImageManager` takes it: without this the
        // renderer multiplies it by the screen's scale, and a page's image
        // comes out nine times the pixels the real library returns (#809).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: hue, saturation: 0.5, brightness: 0.9, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}

/// The live `changes()` streams. Locked because a stream may terminate on any
/// thread.
private final class ChangeSubscribers: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Void>.Continuation] = [:]

    func add(_ continuation: AsyncStream<Void>.Continuation) -> UUID {
        let key = UUID()
        lock.lock()
        defer { lock.unlock() }
        continuations[key] = continuation
        return key
    }

    func remove(_ key: UUID) {
        lock.lock()
        defer { lock.unlock() }
        continuations[key] = nil
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return continuations.count
    }

    /// Yields outside the lock: a yield may terminate a stream.
    func fire() {
        lock.lock()
        let live = Array(continuations.values)
        lock.unlock()
        live.forEach { $0.yield() }
    }
}

extension FakeRecordAlbumLibrary {
    /// `n` still photos, one per day ending on `today`, oldest first:
    /// ids `uitest-photo-1…n`, no album.
    ///
    /// With `mixedAspects` the photos alternate portrait (3:4) and landscape
    /// (3:2), the first being portrait.
    /// With `aspects` the photos take those width-over-height ratios in turn
    /// (`-UITestAspects 0.75,0.5625`), taking over from `mixedAspects`.
    static func generatedPhotos(count: Int, today: Date, calendar: Calendar = .autoupdatingCurrent,
                                mixedAspects: Bool = false, aspects: [CGFloat] = []) -> [Asset] {
        guard count > 0 else { return [] }
        return (0..<count).map { offset in
            let daysAgo = count - 1 - offset
            return Asset(id: "uitest-photo-\(offset + 1)",
                         creationDate: calendar.date(byAdding: .day, value: -daysAgo, to: today),
                         aspectRatio: aspects.isEmpty ? (mixedAspects ? (offset % 2 == 0 ? 0.75 : 1.5) : nil)
                                                      : aspects[offset % aspects.count])
        }
    }

    /// The library for UI tests: with `-UITestRecordPhotos <n>` it holds `n`
    /// generated photos dated one per day back from `DAYSCAM_FAKE_TODAY`
    /// (or the real today). `nil` without the argument, so the caller uses
    /// the real library. `-UITestPhotoAccess` picks the status (default full;
    /// `notDetermined` is undecided until asked, then grants full access);
    /// `-UITestMixedAspects` alternates portrait and landscape photos;
    /// `-UITestAspects a,b,…` gives them those ratios in turn;
    /// `-UITestAlbumListDelay <seconds>` slows the album list (#764);
    /// `-UITestImageDelay <seconds>`, `-UITestImageLowResFirst` and
    /// `-UITestImageFailure` slow, stage and fail the images read for the
    /// viewer and the two export previews (`displayImageUpdates`, #810).
    static func forUITests(arguments: [String] = ProcessInfo.processInfo.arguments,
                           environment: [String: String] = ProcessInfo.processInfo.environment,
                           calendar: Calendar = .autoupdatingCurrent) -> FakeRecordAlbumLibrary? {
        guard let index = arguments.firstIndex(of: "-UITestRecordPhotos"),
              arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]) else { return nil }
        let today = DayCountCalculator.debugFakeToday(environment: environment, calendar: calendar) ?? Date()
        var status = PHAuthorizationStatus.authorized
        if let accessIndex = arguments.firstIndex(of: "-UITestPhotoAccess"),
           arguments.indices.contains(accessIndex + 1) {
            switch arguments[accessIndex + 1] {
            case "limited": status = .limited
            case "denied", "withdrawn": status = .denied
            case "notDetermined": status = .notDetermined
            default: break
            }
        }
        var aspects: [CGFloat] = []
        if let aspectsIndex = arguments.firstIndex(of: "-UITestAspects"), arguments.indices.contains(aspectsIndex + 1) {
            aspects = arguments[aspectsIndex + 1].split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) }
        }
        let fake = FakeRecordAlbumLibrary(status: status, assets: generatedPhotos(count: count, today: today, calendar: calendar,
                                                                            mixedAspects: arguments.contains("-UITestMixedAspects"),
                                                                            aspects: aspects))
        if let delayIndex = arguments.firstIndex(of: "-UITestAlbumListDelay"), arguments.indices.contains(delayIndex + 1),
           let delay = Double(arguments[delayIndex + 1]) {
            fake.albumListDelay = delay
        }
        if let delayIndex = arguments.firstIndex(of: "-UITestImageDelay"), arguments.indices.contains(delayIndex + 1),
           let delay = Double(arguments[delayIndex + 1]) {
            fake.displayImageDelay = delay
        }
        fake.servesLowResolutionFirst = arguments.contains("-UITestImageLowResFirst")
        if arguments.contains("-UITestImageFailure") { fake.displayImageFailure = .imageUnavailable }
        return fake
    }
}
#endif
