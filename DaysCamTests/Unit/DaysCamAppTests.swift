import XCTest
@testable import DaysCam

/// `-UITestSeedStartDate` (#825): the Debug-only launch argument that lets a
/// UI test start its seeded record on a chosen day with one launch.
@MainActor
final class DaysCamAppTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaysCamAppTests-\(UUID().uuidString)", isDirectory: true)
        suiteName = "DaysCamAppTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    /// A store as a relaunch on the same directory finds it; "today" is
    /// 2026-01-10.
    private func makeStore() throws -> ProfileStore {
        let today = try XCTUnwrap(DateFixture.taipei.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 12)))
        let store = ProfileStore(directory: directory, calendar: DateFixture.taipei, now: { today },
                                 defaults: defaults, scheduler: ProfileStore.immediateScheduler)
        store.load()
        return store
    }

    private func seed(_ store: ProfileStore, _ arguments: [String]) {
        DaysCamApp.seedUITestStartDate(in: store, directory: directory, arguments: arguments)
    }

    private var markerExists: Bool {
        FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(DaysCamApp.uiTestSeedStartDateMarker).path)
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> DateComponents {
        DateComponents(year: year, month: month, day: day)
    }

    /// 1: the first launch on a directory starts the seeded record on the
    /// given day, and the change is on disk.
    func testFirstLaunchSetsTheSeededRecordsStartDate() throws {
        let store = try makeStore()
        XCTAssertEqual(store.profiles.first?.startDate, day(2026, 1, 10), "seeded on today")

        seed(store, ["DaysCam", "-UITestSeedStartDate", "2026-01-01"])

        XCTAssertEqual(store.profiles.map(\.startDate), [day(2026, 1, 1)])
        XCTAssertTrue(markerExists)
        XCTAssertEqual(try makeStore().profiles.map(\.startDate), [day(2026, 1, 1)], "written before returning")
    }

    /// 2: a relaunch on the same directory leaves a start date the test
    /// changed in between alone.
    func testRelaunchKeepsAStartDateChangedAfterwards() throws {
        let arguments = ["DaysCam", "-UITestSeedStartDate", "2026-01-01"]
        let first = try makeStore()
        seed(first, arguments)
        var edited = try XCTUnwrap(first.profiles.first)
        edited.startDate = day(2025, 12, 25)
        try first.updateAndWait(edited)

        let relaunched = try makeStore()
        seed(relaunched, arguments)

        XCTAssertEqual(relaunched.profiles.map(\.startDate), [day(2025, 12, 25)])
    }

    /// A relaunch with another date does not move the record either.
    func testRelaunchWithAnotherDateDoesNothing() throws {
        seed(try makeStore(), ["DaysCam", "-UITestSeedStartDate", "2026-01-01"])

        let relaunched = try makeStore()
        seed(relaunched, ["DaysCam", "-UITestSeedStartDate", "2026-01-05"])

        XCTAssertEqual(relaunched.profiles.map(\.startDate), [day(2026, 1, 1)])
    }

    /// A missing or malformed date changes nothing and leaves no marker, so
    /// it does not use up the directory's one application.
    func testMissingOrMalformedDateDoesNothing() throws {
        let store = try makeStore()
        let malformed = [["DaysCam"],
                         ["DaysCam", "-UITestSeedStartDate"],
                         ["DaysCam", "-UITestSeedStartDate", "2026-1-1"],
                         ["DaysCam", "-UITestSeedStartDate", "2026/01/01"],
                         ["DaysCam", "-UITestSeedStartDate", "2026-02-30"],
                         ["DaysCam", "-UITestSeedStartDate", "2026-13-01"],
                         ["DaysCam", "-UITestSeedStartDate", "-UITestRecordPhotos"],
                         ["DaysCam", "-UITestSeedStartDate", ""]]
        for arguments in malformed {
            seed(store, arguments)
            XCTAssertEqual(store.profiles.map(\.startDate), [day(2026, 1, 10)], "\(arguments)")
            XCTAssertFalse(markerExists, "\(arguments)")
        }
    }

    func testStartDateParsing() {
        XCTAssertEqual(DaysCamApp.uiTestStartDate("2026-01-01"), day(2026, 1, 1))
        XCTAssertEqual(DaysCamApp.uiTestStartDate("2023-08-05"), day(2023, 8, 5))
        XCTAssertEqual(DaysCamApp.uiTestStartDate("2024-02-29"), day(2024, 2, 29))
        XCTAssertNil(DaysCamApp.uiTestStartDate("2025-02-29"))
        XCTAssertNil(DaysCamApp.uiTestStartDate("2026-01-01-01"))
        XCTAssertNil(DaysCamApp.uiTestStartDate("20260101"))
        XCTAssertNil(DaysCamApp.uiTestStartDate("2026-01-0a"))
    }
}
