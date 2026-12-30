import Foundation

/// One-time move from the 0.x sort menu (#767) to the single, user-dragged
/// order (#770): the first launch of this version rearranges `profiles` into
/// what the old setting showed, so no one's list jumps, then forgets the setting.
enum RecordSortMigration {
    /// The old UserDefaults key of the sort menu's choice.
    static let legacyKey = "dayscam.recordSortOrder"
    /// Set once the migration has run, so a later launch never rearranges again.
    static let doneKey = "dayscam.recordSortMigrated"

    /// Runs the migration at most once per install. A failed save leaves the
    /// old setting and the done flag alone, so the next launch tries again.
    static func run(store: ProfileStore, defaults: UserDefaults) {
        guard !defaults.bool(forKey: doneKey) else { return }
        let legacy = defaults.string(forKey: legacyKey)
        if legacy != "custom" {
            do {
                try store.reorder(toIDs: arranged(store.profiles, as: legacy).map(\.id))
            } catch {
                return
            }
        }
        defaults.removeObject(forKey: legacyKey)
        defaults.set(true, forKey: doneKey)
    }

    /// `profiles` in the order the old menu's `choice` showed; an absent or
    /// unknown choice was 最近更新.
    private static func arranged(_ profiles: [CameraProfile], as choice: String?) -> [CameraProfile] {
        switch choice {
        case "startDate":
            return profiles.sorted { lhs, rhs in
                let lhsKey = dayKey(lhs.startDate), rhsKey = dayKey(rhs.startDate)
                if lhsKey != rhsKey { return lhsKey.lexicographicallyPrecedes(rhsKey) }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case "name":
            return profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        default:
            return profiles.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    private static func dayKey(_ components: DateComponents) -> [Int] {
        [components.year ?? 0, components.month ?? 0, components.day ?? 0]
    }
}
