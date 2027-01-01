import Foundation
@testable import DaysCam

/// The wall's marks and the comparison card's pair exactly as they were
/// computed before #813, kept word for word as the oracle of
/// `DayMarkEquivalenceTests` and as the "before" side of the #813
/// measurements. Test-only: nothing in the app calls it. Do not speed it up.
enum DayMarkReference {
    /// One photo's mark.
    struct Mark: Equatable {
        let id: String
        let texts: [String]
        let isBeforeStart: Bool
    }

    /// One month of the wall.
    struct Month: Equatable {
        let id: String
        let title: String
        let marks: [Mark]
    }

    /// `PhotoWallModel.dayMarkTexts` as of `235ac4a`.
    static func dayMarkTexts(creationDate: Date?, profile: CameraProfile,
                             calendar: Calendar) -> (texts: [String], isBeforeStart: Bool) {
        guard let creationDate else { return ([TemplateRenderer.unknownDateText], false) }
        let calculator = DayCountCalculator(calendar: calendar, now: { creationDate })
        let raw = calculator.rawDayDifference(from: profile.startDate)
        if raw < 0 {
            return ([TemplateRenderer.daysBeforeStartText(days: -raw)], true)
        }
        var trimmed = profile
        trimmed.showDayCount = true
        trimmed.showDate = false
        trimmed.showName = false
        let renderer = TemplateRenderer()
        var texts: [String] = []
        var units = DisplayUnit.allCases.filter(profile.displayUnits.contains)
        while !units.isEmpty {
            trimmed.displayUnits = Set(units)
            let text = renderer.render(profile: trimmed, capturedAt: creationDate,
                                       calendar: calendar, moment: .photo)
            if texts.last != text { texts.append(text) }
            units.removeLast()
        }
        return (texts, false)
    }

    /// `PhotoWallModel.sections(for:profile:calendar:)` as of `235ac4a`.
    static func sections(for photos: [RecordPhoto], profile: CameraProfile, calendar: Calendar) -> [Month] {
        var result: [Month] = []
        var pending: (id: String, title: String, cells: [Mark])?
        for photo in photos {
            let key: String
            let title: String
            if let date = photo.creationDate {
                let parts = calendar.dateComponents([.year, .month], from: date)
                key = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
                title = "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月"
            } else {
                key = "unknown"
                title = "日期不明"
            }
            let mark = dayMarkTexts(creationDate: photo.creationDate, profile: profile, calendar: calendar)
            let cell = Mark(id: photo.id, texts: mark.texts, isBeforeStart: mark.isBeforeStart)
            if pending?.id == key {
                pending?.cells.append(cell)
            } else {
                if let done = pending { result.append(Month(id: done.id, title: done.title, marks: done.cells)) }
                pending = (key, title, [cell])
            }
        }
        if let done = pending { result.append(Month(id: done.id, title: done.title, marks: done.cells)) }
        return result
    }

    /// `ComparisonPicker.defaultPair` as of `235ac4a`.
    static func defaultPair(_ candidates: [ComparisonPicker.Candidate],
                            profile: CameraProfile,
                            calendar: Calendar) -> (earliest: ComparisonPicker.Candidate,
                                                    latest: ComparisonPicker.Candidate)? {
        let eligible = candidates.filter { candidate in
            DayCountCalculator(calendar: calendar, now: { candidate.creationDate })
                .rawDayDifference(from: profile.startDate) >= 0
        }
        guard var earliest = eligible.first, var latest = eligible.first else { return nil }
        for candidate in eligible {
            if candidate.creationDate < earliest.creationDate { earliest = candidate }
            if candidate.creationDate >= latest.creationDate { latest = candidate }
        }
        guard earliest.id != latest.id else { return nil }
        let gap = calendar.dateComponents([.day],
                                          from: calendar.startOfDay(for: earliest.creationDate),
                                          to: calendar.startOfDay(for: latest.creationDate)).day ?? 0
        guard gap >= ComparisonPicker.minimumGapDays else { return nil }
        return (earliest, latest)
    }
}

extension DayMarkReference.Month {
    /// The wall's own section in the oracle's shape, so the two compare.
    init(_ section: PhotoWallModel.Section) {
        self.init(id: section.id, title: section.title,
                  marks: section.cells.map { .init(id: $0.id, texts: $0.dayTexts, isBeforeStart: $0.isBeforeStart) })
    }
}
