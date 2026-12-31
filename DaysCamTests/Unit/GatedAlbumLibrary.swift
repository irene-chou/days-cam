import Photos
import UIKit
@testable import DaysCam

/// A `FakeRecordAlbumLibrary` whose album removal and deletion a test can
/// hold open, to look at a view model while it waits (#805).
@MainActor
final class GatedAlbumLibrary: RecordAlbumLibrary {
    let base: FakeRecordAlbumLibrary
    /// Awaited inside `removeAssets` before it changes anything.
    var onRemoveAssets: (@MainActor () async -> Void)?
    /// Awaited inside `deleteAssets` before it changes anything.
    var onDeleteAssets: (@MainActor () async -> Void)?

    init(base: FakeRecordAlbumLibrary) {
        self.base = base
    }

    func authorizationStatus() -> PHAuthorizationStatus { base.authorizationStatus() }
    func requestReadWriteAccess() async -> PHAuthorizationStatus { await base.requestReadWriteAccess() }
    func photos(albumIdentifier: String?, fallbackIDs: [String]) -> [RecordPhoto] {
        base.photos(albumIdentifier: albumIdentifier, fallbackIDs: fallbackIDs)
    }
    func photoCount(albumIdentifier: String?, fallbackIDs: [String]) -> Int? {
        base.photoCount(albumIdentifier: albumIdentifier, fallbackIDs: fallbackIDs)
    }
    func userAlbums() -> [AlbumSummary] { base.userAlbums() }
    func loadUserAlbums() async -> [AlbumSummary] { await base.loadUserAlbums() }
    func albumTitle(identifier: String?) -> String? { base.albumTitle(identifier: identifier) }
    func assetIDs(inAlbum albumIdentifier: String) -> Set<String> { base.assetIDs(inAlbum: albumIdentifier) }
    func addAssets(_ ids: [String], albumIdentifier: String?, albumTitle: String) async throws -> String {
        try await base.addAssets(ids, albumIdentifier: albumIdentifier, albumTitle: albumTitle)
    }
    func createAlbum(title: String) async throws -> String { try await base.createAlbum(title: title) }
    func removeAssets(_ ids: [String], fromAlbum albumIdentifier: String) async throws {
        await onRemoveAssets?()
        try await base.removeAssets(ids, fromAlbum: albumIdentifier)
    }
    func deleteAssets(_ ids: [String]) async -> Bool {
        await onDeleteAssets?()
        return await base.deleteAssets(ids)
    }
    func changes() -> AsyncStream<Void> { base.changes() }
    func thumbnail(id: String, targetSize: CGSize) async -> UIImage? {
        await base.thumbnail(id: id, targetSize: targetSize)
    }
    func displayImage(id: String, targetSize: CGSize) async -> UIImage? {
        await base.displayImage(id: id, targetSize: targetSize)
    }
    func fullImage(id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage {
        try await base.fullImage(id: id, progress: progress)
    }
    func startCaching(ids: [String], targetSize: CGSize) { base.startCaching(ids: ids, targetSize: targetSize) }
}
