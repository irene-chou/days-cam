import XCTest
@testable import DaysCam

/// #813: the wall's marks and the comparison card's pair must read exactly as
/// they did before the computation was made cheaper. Every case compares the
/// app's result with `DayMarkReference`, the old implementation kept word for
/// word, over seeded random data: many start dates, every non-empty unit
/// choice, month, year and leap-day crossings, daylight-saving zones (some
/// changing at midnight), photos before the start date, without a date,
/// several a day and several in the same second.
@MainActor
final class DayMarkEquivalenceTests: XCTestCase {
    // MARK: - Seeded data

    /// SplitMix64, so a failing case can be rebuilt from its index.
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    struct Case {
        let index: Int
        let calendar: Calendar
        let profile: CameraProfile
        let photos: [RecordPhoto]

        var label: String {
            "case \(index) \(calendar.identifier) \(calendar.timeZone.identifier) start "
                + "\(profile.startDate.year ?? -1)-\(profile.startDate.month ?? -1)-\(profile.startDate.day ?? -1) "
                + "units \(DisplayUnit.allCases.filter(profile.displayUnits.contains).map(\.rawValue)) "
                + "\(profile.countingRule.rawValue) \(profile.dayCountFormat.rawValue) age \(profile.useAgeWording)"
        }
    }

    /// Zones with ordinary, midnight, half-hour and no daylight saving, and
    /// one that skipped a whole day (Apia, 2011-12-30).
    static let timeZones = ["Asia/Taipei", "America/New_York", "Europe/London", "America/Havana", "Asia/Beirut",
                            "America/Santiago", "America/Sao_Paulo", "Pacific/Apia", "Australia/Lord_Howe",
                            "Asia/Kathmandu", "UTC", "Africa/Cairo", "America/Asuncion", "Asia/Tehran"]
    static let calendars: [Calendar.Identifier] = [.gregorian, .gregorian, .gregorian, .gregorian, .gregorian,
                                                   .republicOfChina, .buddhist, .japanese]

    /// The 15 non-empty unit choices.
    static let unitChoices: [Set<DisplayUnit>] = (1..<16).map { bits in
        Set(DisplayUnit.allCases.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
    }

    static let day: TimeInterval = 86_400

    static func makeCase(_ index: Int, photoCount: ClosedRange<Int> = 500...700) -> Case {
        var generator = Generator(state: UInt64(index) &* 7919 &+ 813)
        var calendar = Calendar(identifier: calendars[index % calendars.count])
        calendar.timeZone = TimeZone(identifier: timeZones[index % timeZones.count]) ?? .gmt
        let zone = calendar.timeZone

        // 2008-01-01 … 2026-12-31 UTC.
        let anchor = Date(timeIntervalSince1970: TimeInterval(Int.random(in: 1_199_145_600...1_798_675_200,
                                                                         using: &generator)))
        func transitions(from start: Date, count: Int) -> [Date] {
            var found: [Date] = []
            var cursor = start
            while found.count < count, let next = zone.nextDaylightSavingTimeTransition(after: cursor) {
                found.append(next)
                cursor = next
            }
            return found
        }
        func yearMonthDay(_ date: Date) -> DateComponents {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return DateComponents(year: parts.year, month: parts.month, day: parts.day)
        }

        var startDate = yearMonthDay(anchor)
        switch (index / 2) % 10 {
        case 0:
            // The day a daylight-saving change falls on.
            if let change = transitions(from: anchor, count: 1).first { startDate = yearMonthDay(change) }
        case 1:
            if let change = transitions(from: anchor, count: 1).first {
                startDate = yearMonthDay(change.addingTimeInterval(Self.day))
            }
        case 2:
            // A leap day, in the calendar's own year numbering.
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = zone
            let year = [2008, 2012, 2016, 2020, 2024][index % 5]
            if let leapDay = gregorian.date(from: DateComponents(year: year, month: 2, day: 29, hour: 12)) {
                startDate = yearMonthDay(leapDay)
            }
        case 3:
            startDate.day = 31
        case 4:
            // Names no day: every mark counts from "no start date".
            startDate = index % 4 == 0 ? DateComponents() : DateComponents(year: startDate.year, month: startDate.month)
        case 5:
            // After every photo.
            startDate = yearMonthDay(anchor.addingTimeInterval(3000 * Self.day))
        case 6:
            startDate = yearMonthDay(Date(timeIntervalSince1970: 0))
        default:
            break
        }

        let profile = CameraProfile(name: index % 3 == 0 ? "小寶" : " ",
                                    startDate: startDate,
                                    countingRule: index % 2 == 0 ? .dayOne : .dayZero,
                                    showDayCount: index % 5 != 0,
                                    showDate: index % 3 == 1,
                                    showName: index % 4 == 1,
                                    displayUnits: unitChoices[index % unitChoices.count],
                                    useAgeWording: (index / 15) % 2 == 1,
                                    dayCountFormat: DayCountFormat.allCases[(index / 3) % DayCountFormat.allCases.count],
                                    showOverlay: index % 6 != 0)

        let base = calendar.date(from: startDate).flatMap { startDate.day == nil ? nil : $0 } ?? anchor
        let changes = transitions(from: base.addingTimeInterval(-400 * Self.day), count: 14)
        let busyDays = (0..<12).map { _ in
            base.addingTimeInterval(TimeInterval.random(in: (-300 * Self.day)...(2200 * Self.day), using: &generator))
        }
        let count = Int.random(in: photoCount, using: &generator)
        var dates: [Date?] = []
        dates.reserveCapacity(count)
        while dates.count < count {
            let roll = Int.random(in: 0..<100, using: &generator)
            let date: Date?
            switch roll {
            case 0..<33:
                date = base.addingTimeInterval(TimeInterval.random(in: (-400 * Self.day)...(2200 * Self.day),
                                                                   using: &generator))
            case 33..<53:
                // Several photos on the same few days.
                let busy = busyDays[Int.random(in: 0..<busyDays.count, using: &generator)]
                date = calendar.startOfDay(for: busy)
                    .addingTimeInterval(TimeInterval(Int.random(in: 0..<82_800, using: &generator)))
            case 53..<63:
                // The same instant as an earlier photo.
                date = dates.isEmpty ? base : dates[Int.random(in: 0..<dates.count, using: &generator)]
            case 63..<77:
                // Around the start date, to the second.
                let offsets: [TimeInterval] = [0, -1, 1, -0.5, 0.5]
                date = roll < 66
                    ? calendar.startOfDay(for: base).addingTimeInterval(offsets[Int.random(in: 0..<offsets.count,
                                                                                           using: &generator)])
                    : base.addingTimeInterval(TimeInterval(Int.random(in: -259_200...259_200, using: &generator)))
            case 77..<92:
                // Around a daylight-saving change, to the second.
                guard !changes.isEmpty else {
                    date = base.addingTimeInterval(TimeInterval(Int.random(in: -86_400...86_400, using: &generator)))
                    break
                }
                let change = changes[Int.random(in: 0..<changes.count, using: &generator)]
                date = roll < 80
                    ? change.addingTimeInterval(TimeInterval(Int.random(in: -1...1, using: &generator)))
                    : change.addingTimeInterval(TimeInterval(Int.random(in: -93_600...93_600, using: &generator)))
            case 92..<96:
                // A day's first and last moments.
                let start = calendar.startOfDay(for: base.addingTimeInterval(
                    TimeInterval.random(in: (-400 * Self.day)...(2200 * Self.day), using: &generator)))
                date = roll < 94 ? start : start.addingTimeInterval(-0.001)
            default:
                date = nil
            }
            dates.append(date)
        }
        // The library's order (no date first, then oldest first), except
        // every fourth case, which stays shuffled as the generator left it.
        if index % 4 != 3 {
            dates.sort { ($0 ?? .distantPast) < ($1 ?? .distantPast) }
        }
        let photos = dates.enumerated().map { RecordPhoto(id: "p\($0.offset)", creationDate: $0.element) }
        return Case(index: index, calendar: calendar, profile: profile, photos: photos)
    }

    // MARK: - #813-1: the wall's sections

    func testSectionsMatchTheReferenceOverRandomAlbums() {
        var failures = 0
        var photos = 0
        var beforeStart = 0
        var undated = 0
        var severalTexts = 0
        var sharedDays = 0
        for index in 0..<240 where failures < 5 {
            let testCase = Self.makeCase(index)
            XCTAssertGreaterThanOrEqual(testCase.photos.count, 500)
            let expected = DayMarkReference.sections(for: testCase.photos, profile: testCase.profile,
                                                     calendar: testCase.calendar)
            let actual = PhotoWallModel.sections(for: testCase.photos, profile: testCase.profile,
                                                 calendar: testCase.calendar).map(DayMarkReference.Month.init)
            if let difference = Self.firstDifference(expected, actual) {
                failures += 1
                XCTFail("\(testCase.label): \(difference)")
            }
            let marks = expected.flatMap(\.marks)
            photos += marks.count
            beforeStart += marks.filter(\.isBeforeStart).count
            undated += testCase.photos.filter { $0.creationDate == nil }.count
            severalTexts += marks.filter { $0.texts.count > 1 }.count
            let days = Set(testCase.photos.compactMap { $0.creationDate.map(testCase.calendar.startOfDay(for:)) })
            sharedDays += testCase.photos.count - days.count
        }
        // The data really holds what the card lists.
        XCTAssertGreaterThanOrEqual(photos, 240 * 500)
        XCTAssertGreaterThan(beforeStart, 5000)
        XCTAssertGreaterThan(undated, 2000)
        XCTAssertGreaterThan(severalTexts, 5000)
        XCTAssertGreaterThan(sharedDays, 20_000)
    }

    /// The first place two walls differ, in a line short enough to read.
    static func firstDifference(_ expected: [DayMarkReference.Month], _ actual: [DayMarkReference.Month]) -> String? {
        guard expected != actual else { return nil }
        guard expected.count == actual.count else { return "months \(expected.count) vs \(actual.count)" }
        for (old, new) in zip(expected, actual) where old != new {
            guard old.id == new.id, old.title == new.title else {
                return "month \(old.id)「\(old.title)」 vs \(new.id)「\(new.title)」"
            }
            guard old.marks.count == new.marks.count else {
                return "month \(old.id): \(old.marks.count) vs \(new.marks.count) photos"
            }
            for (oldMark, newMark) in zip(old.marks, new.marks) where oldMark != newMark {
                return "month \(old.id) \(oldMark) vs \(newMark)"
            }
        }
        return "differs"
    }

    // MARK: - #813-2: the comparison card's pair

    private func assertSamePair(_ candidates: [ComparisonPicker.Candidate], profile: CameraProfile,
                                calendar: Calendar, _ label: @autoclosure () -> String) -> Bool? {
        let expected = DayMarkReference.defaultPair(candidates, profile: profile, calendar: calendar)
        let actual = ComparisonPicker.defaultPair(candidates, profile: profile, calendar: calendar)
        if expected?.earliest != actual?.earliest || expected?.latest != actual?.latest {
            XCTFail("\(label()): \(String(describing: expected)) vs \(String(describing: actual))")
            return nil
        }
        return expected != nil
    }

    func testDefaultPairMatchesTheReferenceOverRandomAlbums() {
        var found = 0
        var missing = 0
        var failures = 0
        func record(_ result: Bool?) {
            switch result {
            case true?: found += 1
            case false?: missing += 1
            case nil: failures += 1
            }
        }
        // Whole albums, as the wall hands them over; every seventh with
        // repeated ids, which can make the two ends the same photo.
        for index in 0..<240 where failures < 5 {
            let testCase = Self.makeCase(index)
            let candidates = testCase.photos.enumerated().compactMap { offset, photo in
                photo.creationDate.map {
                    ComparisonPicker.Candidate(id: index % 7 == 0 ? "p\(offset % 3)" : photo.id, creationDate: $0)
                }
            }
            record(assertSamePair(candidates, profile: testCase.profile, calendar: testCase.calendar, testCase.label))
        }
        // A handful of photos around the start date and the seven-day gap.
        for index in 0..<480 where failures < 5 {
            let testCase = Self.makeCase(index, photoCount: 40...60)
            var generator = Generator(state: UInt64(index) &+ 99)
            let dated = testCase.photos.filter { $0.creationDate != nil }
            let first = Int.random(in: 0..<max(dated.count - 1, 1), using: &generator)
            var candidates = dated.dropFirst(first).prefix(Int.random(in: 0...3, using: &generator)).compactMap { photo in
                photo.creationDate.map { ComparisonPicker.Candidate(id: photo.id, creationDate: $0) }
            }
            if let last = candidates.last, index % 2 == 0 {
                let days = TimeInterval(Int.random(in: 5...9, using: &generator))
                candidates.append(.init(id: index % 5 == 0 ? last.id : "later",
                                        creationDate: last.creationDate.addingTimeInterval(days * Self.day)))
            }
            record(assertSamePair(candidates, profile: testCase.profile, calendar: testCase.calendar,
                                  "small \(testCase.label)"))
        }
        XCTAssertGreaterThan(found, 100, "cases with a pair")
        XCTAssertGreaterThan(missing, 100, "cases without one")
    }

    // MARK: - Marks are computed when read, once a day

    private func wallPhotos() throws -> (photos: [RecordPhoto], profile: CameraProfile) {
        let morning = try XCTUnwrap(DateFixture.date(2026, 3, 5, hour: 8))
        let night = try XCTUnwrap(DateFixture.date(2026, 3, 5, hour: 23, minute: 59, second: 59))
        let nextDay = try XCTUnwrap(DateFixture.date(2026, 3, 6))
        let before = try XCTUnwrap(DateFixture.date(2026, 2, 27, hour: 12))
        let photos = [RecordPhoto(id: "undated", creationDate: nil), RecordPhoto(id: "before", creationDate: before),
                      RecordPhoto(id: "morning", creationDate: morning), RecordPhoto(id: "night", creationDate: night),
                      RecordPhoto(id: "next", creationDate: nextDay)]
        return (photos, CameraProfile(name: "小寶", startDate: DateFixture.components(2026, 3, 1),
                                      displayUnits: [.week, .day]))
    }

    func testBuildingTheWallComputesNoMarkAndReadingComputesOneADay() throws {
        let (photos, profile) = try wallPhotos()
        let sections = PhotoWallModel.sections(for: photos, profile: profile, calendar: DateFixture.taipei)
        XCTAssertEqual(sections.map(\.title), ["日期不明", "2026 年 2 月", "2026 年 3 月"])
        let cells = sections.flatMap(\.cells)
        let cache = try XCTUnwrap(cells.first).marks
        XCTAssertTrue(cells.allSatisfy { $0.marks === cache }, "one cache for the whole wall")
        XCTAssertEqual(cache.computedDayCount, 0, "nothing computed until a cell is read")

        XCTAssertEqual(cells[2].dayTexts, ["5 天", "0 週"])
        XCTAssertEqual(cache.computedDayCount, 1)
        XCTAssertEqual(cells[3].dayTexts, ["5 天", "0 週"], "the same day, to its last second")
        XCTAssertFalse(cells[3].isBeforeStart)
        XCTAssertEqual(cache.computedDayCount, 1, "shared with the morning's photo")
        XCTAssertEqual(cells[4].dayTexts, ["6 天", "0 週"])
        XCTAssertEqual(cells[1].dayTexts, ["前 2 天"])
        XCTAssertTrue(cells[1].isBeforeStart)
        XCTAssertEqual(cells[0].dayTexts, ["日期不明"])
        XCTAssertFalse(cells[0].isBeforeStart)
        XCTAssertEqual(cache.computedDayCount, 3, "a photo without a date is not a day")
    }

    /// Cells compare as when they stored their texts: by id and mark.
    func testCellsCompareByIdAndMarkAcrossWalls() throws {
        let (photos, profile) = try wallPhotos()
        let calendar = DateFixture.taipei
        let wall = PhotoWallModel.sections(for: photos, profile: profile, calendar: calendar)
        XCTAssertEqual(wall, PhotoWallModel.sections(for: photos, profile: profile, calendar: calendar))

        var renamed = profile
        renamed.name = "大寶"
        XCTAssertEqual(wall, PhotoWallModel.sections(for: photos, profile: renamed, calendar: calendar),
                       "the name is not part of a mark")
        var recounted = profile
        recounted.countingRule = .dayZero
        XCTAssertNotEqual(wall, PhotoWallModel.sections(for: photos, profile: recounted, calendar: calendar))

        let cells = wall.flatMap(\.cells)
        XCTAssertNotEqual(cells[2], cells[3], "different photos")
        let cache = cells[2].marks
        XCTAssertEqual(PhotoWallModel.Cell(id: "a", creationDate: cells[2].creationDate, marks: cache),
                       PhotoWallModel.Cell(id: "a", creationDate: cells[3].creationDate, marks: cache),
                       "another moment of the same day reads the same")
        XCTAssertNotEqual(PhotoWallModel.Cell(id: "a", creationDate: cells[3].creationDate, marks: cache),
                          PhotoWallModel.Cell(id: "a", creationDate: cells[4].creationDate, marks: cache))
    }

    // MARK: - What the day-keyed cache rests on

    /// #813 做法 1: under one profile a mark depends only on which calendar
    /// day (`calendar.startOfDay`) the photo was taken, and so does the month
    /// it is filed under.
    func testTheMarkAndTheMonthDependOnlyOnTheCalendarDay() {
        var failures = 0
        var checked = 0
        for index in 0..<120 where failures < 5 {
            let testCase = Self.makeCase(index, photoCount: 200...260)
            let calendar = testCase.calendar
            for date in testCase.photos.compactMap(\.creationDate) where failures < 5 {
                let dayStart = calendar.startOfDay(for: date)
                let own = DayMarkReference.dayMarkTexts(creationDate: date, profile: testCase.profile, calendar: calendar)
                let days = DayMarkReference.dayMarkTexts(creationDate: dayStart, profile: testCase.profile,
                                                         calendar: calendar)
                let ownMonth = calendar.dateComponents([.year, .month], from: date)
                let dayMonth = calendar.dateComponents([.year, .month], from: dayStart)
                checked += 1
                if own.texts != days.texts || own.isBeforeStart != days.isBeforeStart
                    || ownMonth.year != dayMonth.year || ownMonth.month != dayMonth.month
                    || calendar.startOfDay(for: dayStart) != dayStart {
                    failures += 1
                    XCTFail("\(testCase.label) \(date.timeIntervalSince1970): \(own) vs \(days)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 20_000)
    }
}
