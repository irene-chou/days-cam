import XCTest
@testable import DaysCam

/// #789 QA: what deleting the last record must not bring back.
final class LastRecordDeletionAcceptanceTests: XCTestCase {
    private var directory: URL!
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var held: [DispatchWorkItem] = []

    private var fileURL: URL { directory.appendingPathComponent("profiles.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "qa789-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        held = []
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> ProfileStore {
        ProfileStore(directory: directory, defaults: defaults,
                     scheduler: { _, work in self.held.append(work) },
                     notificationCenter: NotificationCenter(),
                     seedsFreshInstall: false)
    }

    /// An edit still waiting out its debounce must not recreate the file
    /// after the last record is gone.
    func testAPendingWriteDoesNotBringTheDeletedRecordBack() throws {
        let store = makeStore()
        store.load()
        var record = try store.add(CameraProfile(name: "唯一", startDate: DateFixture.components(2026, 1, 1)))
        record.name = "改過"
        try store.update(record)
        XCTAssertFalse(held.isEmpty, "an edit is waiting to be written")

        try store.delete(id: record.id)
        store.flush()
        held.forEach { $0.perform() }

        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(makeStore().load(), [])
    }

    /// A migrated install that once set a corrupt file aside keeps it; after
    /// every record is deleted the next launch stays empty and leaves it.
    func testAnOldCorruptFileDoesNotSeedAfterEveryRecordIsDeleted() throws {
        try Data("not json".utf8).write(to: fileURL)
        LegacyDataMigrator.markMigrated(defaults: defaults)
        let store = makeStore()
        store.load()
        XCTAssertTrue(store.didRecoverFromCorruption, "recovery itself is unchanged")
        XCTAssertEqual(store.profiles.count, 1)
        try store.delete(id: try XCTUnwrap(store.profiles.first).id)

        let relaunch = makeStore()
        XCTAssertEqual(relaunch.load(), [])
        XCTAssertFalse(relaunch.didRecoverFromCorruption)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("profiles.json.corrupt-") }, "\(names)")
    }
}
