import Foundation

/// Formats a duration as `MM:SS`, or `H:MM:SS` once it reaches an hour.
enum TBDurationFormat {
    static func string(from interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

/// End of the span that should be recorded, never past an optional cap (the
/// scheduled end of a Pomodoro work interval).
enum TBStudyClock {
    static func accrueEnd(anchor: Date, now: Date, cap: Date?) -> Date? {
        let end = min(now, cap ?? now)
        guard end > anchor else {
            return nil
        }
        return end
    }
}

/// Local-day study totals in UserDefaults.
///
/// The dictionary key is `dailyStudySeconds`, and each entry is `yyyy-MM-dd`
/// (local calendar) mapped to seconds. Reading "today" is empty after the
/// local day rolls over, which is the daily reset. Older days stay stored.
struct TBStudyLedger {
    static let defaultsKey = "dailyStudySeconds"

    var defaults: UserDefaults
    var calendar: Calendar

    func seconds(on date: Date) -> TimeInterval {
        load()[dayKey(for: date)] ?? 0
    }

    /// Adds the wall-clock span, splitting it at each local midnight so a
    /// session that crosses midnight is attributed to the day it accrues on.
    func add(from start: Date, to end: Date) {
        guard end > start else {
            return
        }
        var totals = load()
        var cursor = start
        while cursor < end {
            let dayStart = calendar.startOfDay(for: cursor)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart),
                  nextDay > cursor else {
                break
            }
            let sliceEnd = min(end, nextDay)
            let key = dayKey(for: cursor)
            totals[key, default: 0] += sliceEnd.timeIntervalSince(cursor)
            cursor = sliceEnd
        }
        save(totals)
    }

    func dayKey(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0,
            parts.month ?? 0,
            parts.day ?? 0
        )
    }

    private func load() -> [String: Double] {
        let raw = defaults.dictionary(forKey: Self.defaultsKey) ?? [:]
        var totals: [String: Double] = [:]
        for (key, value) in raw {
            if let number = value as? NSNumber {
                totals[key] = number.doubleValue
            }
        }
        return totals
    }

    private func save(_ totals: [String: Double]) {
        defaults.set(totals, forKey: Self.defaultsKey)
    }
}
