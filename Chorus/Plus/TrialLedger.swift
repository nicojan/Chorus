import Foundation

enum TrialState: Equatable, Sendable {
    case notStarted
    case active(ends: Date)
    case ended
}

/// When each Plus feature's 14-day trial started, kept in UserDefaults.
/// Honor-based like the rest of Plus: deleting the preferences resets it.
struct TrialLedger {
    static let length: TimeInterval = 14 * 86_400
    static let key = "chorus.plus.trialStarts"
    /// Features whose trial has been seen to end. Kept so that moving the
    /// clock back does not open a trial again.
    static let endedKey = "chorus.plus.trialsEnded"

    let defaults: UserDefaults
    let now: () -> Date

    func startDate(_ feature: PremiumFeature) -> Date? {
        (defaults.dictionary(forKey: Self.key)?[feature.rawValue]) as? Date
    }

    /// Starts the feature's trial unless it already started, and returns the
    /// start date. An ended trial never restarts.
    @discardableResult
    func start(_ feature: PremiumFeature) -> Date {
        if let existing = startDate(feature) { return existing }
        let date = now()
        let updated = (defaults.dictionary(forKey: Self.key) ?? [:]).merging([feature.rawValue: date]) { $1 }
        defaults.set(updated, forKey: Self.key)
        return date
    }

    func state(_ feature: PremiumFeature) -> TrialState {
        guard let stored = startDate(feature) else { return .notStarted }
        let ended = defaults.stringArray(forKey: Self.endedKey) ?? []
        if ended.contains(feature.rawValue) { return .ended }
        // A start in the future means the clock was ahead when the trial
        // began. Move the start back to now, so the trial runs 14 days from
        // here, as Settings' "days left" already says.
        let start = min(stored, now())
        if start != stored {
            let updated = (defaults.dictionary(forKey: Self.key) ?? [:]).merging([feature.rawValue: start]) { $1 }
            defaults.set(updated, forKey: Self.key)
        }
        let ends = start.addingTimeInterval(Self.length)
        guard now() >= ends else { return .active(ends: ends) }
        defaults.set(ended + [feature.rawValue], forKey: Self.endedKey)
        return .ended
    }

    /// Whole days left, counting a part day as one; 0 once it has ended.
    /// Never more than a trial's length, even when the clock was ahead at the start.
    static func daysLeft(until end: Date, now: Date) -> Int {
        let seconds = min(end.timeIntervalSince(now), length)
        return seconds <= 0 ? 0 : Int((seconds / 86_400).rounded(.up))
    }
}
