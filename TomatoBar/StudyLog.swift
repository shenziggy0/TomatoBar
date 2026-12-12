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
final class TBStudyLedger {
    static let defaultsKey = "dailyStudySeconds"

    static let checkpointKey = "dailyStudyCheckpoint"
    static let checkpointInterval: TimeInterval = 15

    let defaults: UserDefaults
    private let calendar: Calendar
    private var totals: [String: Double]
    private var changed: [String: Double] = [:]
    private var sinceCheckpoint: TimeInterval = 0

    init(defaults: UserDefaults, calendar: Calendar) {
        self.defaults = defaults
        self.calendar = calendar
        self.totals = Self.load(defaults, key: Self.defaultsKey)
        // 检查点只包含已实际计时的日期及累计秒数。进程异常退出后不推算停机时长。
        // 采用累计值而非差值，即使在更新历史后、清掉检查点前崩溃也不会重复入账。
        let checkpoint = Self.load(defaults, key: Self.checkpointKey)
        if !checkpoint.isEmpty {
            for (day, seconds) in checkpoint {
                totals[day] = max(totals[day] ?? 0, seconds)
            }
            defaults.set(totals, forKey: Self.defaultsKey)
            defaults.removeObject(forKey: Self.checkpointKey)
        }
    }

    func seconds(on date: Date) -> TimeInterval {
        totals[dayKey(for: date)] ?? 0
    }

    /// Adds the wall-clock span, splitting it at each local midnight so a
    /// session that crosses midnight is attributed to the day it accrues on.
    func add(from start: Date, to end: Date) {
        guard end > start else {
            return
        }
        var cursor = start
        while cursor < end {
            let dayStart = calendar.startOfDay(for: cursor)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart),
                  nextDay > cursor else {
                break
            }
            let sliceEnd = min(end, nextDay)
            let key = dayKey(for: cursor)
            let elapsed = sliceEnd.timeIntervalSince(cursor)
            totals[key, default: 0] += elapsed
            changed[key] = totals[key]
            sinceCheckpoint += elapsed
            cursor = sliceEnd
            if cursor == nextDay {
                flush()
            }
        }
        if sinceCheckpoint >= Self.checkpointInterval {
            defaults.set(changed, forKey: Self.checkpointKey)
            sinceCheckpoint = 0
        }
    }

    /// 正常结束、跨日和休眠边界才写回兼容旧版本的完整历史。
    func flush() {
        guard !changed.isEmpty else { return }
        defaults.set(totals, forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.checkpointKey)
        changed.removeAll(keepingCapacity: true)
        sinceCheckpoint = 0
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

    private static func load(_ defaults: UserDefaults, key: String) -> [String: Double] {
        let raw = defaults.dictionary(forKey: key) ?? [:]
        var totals: [String: Double] = [:]
        for (key, value) in raw {
            if let number = value as? NSNumber {
                totals[key] = number.doubleValue
            }
        }
        return totals
    }
}
