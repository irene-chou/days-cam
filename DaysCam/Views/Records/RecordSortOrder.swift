import Foundation

/// How the 紀錄 list and the camera's record switcher order records (#767).
enum RecordSortOrder: String, CaseIterable {
    /// `updatedAt`, newest first. The default.
    case recentlyUpdated
    /// `startDate`, earliest first; the same day falls back to the name.
    case startDate
    /// The name, in the system locale's order.
    case name
    /// The order of `ProfileStore.profiles`, which the user drags.
    case custom

    /// UserDefaults key the choice is stored under.
    static let defaultsKey = "dayscam.recordSortOrder"

    /// The stored choice; the default when none is stored or the value is unknown.
    static func stored(in defaults: UserDefaults = .standard) -> RecordSortOrder {
        defaults.string(forKey: defaultsKey).flatMap(RecordSortOrder.init(rawValue:)) ?? .recentlyUpdated
    }

    /// Stores this choice.
    func store(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    /// `profiles` (in store order) arranged by this order. The one function
    /// the list and the camera's switcher share.
    func sorted(_ profiles: [CameraProfile]) -> [CameraProfile] {
        switch self {
        case .recentlyUpdated:
            return profiles.sorted { $0.updatedAt > $1.updatedAt }
        case .startDate:
            return profiles.sorted { lhs, rhs in
                let lhsKey = Self.dayKey(lhs.startDate), rhsKey = Self.dayKey(rhs.startDate)
                if lhsKey != rhsKey { return lhsKey.lexicographicallyPrecedes(rhsKey) }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case .name:
            return profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .custom:
            return profiles
        }
    }

    private static func dayKey(_ components: DateComponents) -> [Int] {
        [components.year ?? 0, components.month ?? 0, components.day ?? 0]
    }
}
