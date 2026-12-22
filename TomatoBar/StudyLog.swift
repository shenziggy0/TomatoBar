import Foundation

/// Formats a duration as `MM:SS`, or `H:MM:SS` once it reaches an hour.
enum TBDurationFormat {
    static func wholeSeconds(_ interval: TimeInterval) -> Int {
        Int(max(0, TBStudyClock.nanoseconds(interval)) / TBStudyClock.unitsPerSecond)
    }

    static func goalPercent(_ interval: TimeInterval, goalMinutes: Int) -> Int {
        guard goalMinutes > 0 else { return 0 }
        // An integral minute divides into exactly 100 equal parts in nanoseconds.
        let onePercent = Int64(goalMinutes) * (60 * TBStudyClock.unitsPerSecond / 100)
        return Int(max(0, TBStudyClock.nanoseconds(interval)) / onePercent)
    }

    static func string(from interval: TimeInterval) -> String {
        let total = wholeSeconds(interval)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

/// Integer arithmetic for measured durations. Persisted totals remain seconds.
enum TBStudyClock {
    static let unitsPerSecond: Int64 = 1_000_000_000

    static func nanoseconds(_ interval: TimeInterval) -> Int64 {
        Int64((interval * Double(unitsPerSecond)).rounded())
    }

    static func seconds(_ units: Int64) -> TimeInterval {
        Double(units) / Double(unitsPerSecond)
    }

    /// A decimal timestamp such as xx:59.999 can be stored as xx:59.998999953.
    /// Use the microsecond value only if it reproduces the identical Date.
    /// This conversion is for calendar placement, never for elapsed time.
    static func calendarPosition(_ date: Date) -> (second: Date, fractionNS: Int64) {
        let second = Date(timeIntervalSinceReferenceDate: floor(date.timeIntervalSinceReferenceDate))
        let fraction = date.timeIntervalSince(second)
        let micros = Int64((fraction * 1_000_000).rounded())
        if second.addingTimeInterval(Double(micros) / 1_000_000) == date {
            return (second, micros * 1_000)
        }
        return (second, nanoseconds(fraction))
    }

    static func accrueEnd<T: Comparable>(anchor: T, now: T, cap: T?) -> T? {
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
/// local day rolls over, which is the daily reset. Days older than
/// `retentionDays` are removed on launch, flush, and day change.
final class TBStudyLedger {
    static let defaultsKey = "dailyStudySeconds"

    static let checkpointKey = "dailyStudyCheckpoint"
    static let checkpointInterval: TimeInterval = 15
    /// Keep today and the previous 89 local days. Older keys are dropped.
    static let retentionDays = 90

    let defaults: UserDefaults
    private let calendar: Calendar
    private let clock: () -> Date
    private var totals: [String: Double]
    private var changed: [String: Double] = [:]
    private var sinceCheckpointNS: Int64 = 0

    init(defaults: UserDefaults, calendar: Calendar, clock: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.calendar = calendar
        self.clock = clock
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
        pruneExpired(relativeTo: clock())
    }

    func seconds(on date: Date) -> TimeInterval {
        totals[dayKey(for: date)] ?? 0
    }

    /// Oldest first, including empty days. Use calendar days across DST boundaries.
    func week(ending date: Date) -> [TBStudyDay] {
        let today = calendar.startOfDay(for: date)
        return (-6...0).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return TBStudyDay(date: day, seconds: seconds(on: day))
        }
    }

    func add(from start: Date, to end: Date) {
        let a = TBStudyClock.calendarPosition(start)
        let b = TBStudyClock.calendarPosition(end)
        let whole = TBStudyClock.nanoseconds(b.second.timeIntervalSince(a.second))
        add(from: start, nanoseconds: whole + b.fractionNS - a.fractionNS)
    }

    /// Only pass whole seconds to Calendar. Keep the subsecond position in
    /// integer units so midnight minus a delayed tick cannot shift credit.
    func add(from start: Date, offsetNS: Int64 = 0, nanoseconds: Int64) {
        guard nanoseconds > 0 else { return }
        let (second, fractionNS) = TBStudyClock.calendarPosition(start)
        let position = fractionNS + offsetNS
        let units = TBStudyClock.unitsPerSecond
        // A clock correction can produce a negative offset. Use floor division
        // so the remainder always belongs to the second containing the cursor.
        var fraction = position % units
        if fraction < 0 { fraction += units }
        var cursor = second.addingTimeInterval(TimeInterval((position - fraction) / units))
        var remaining = nanoseconds
        while remaining > 0 {
            guard let boundary = calendar.dateInterval(of: .day, for: cursor)?.end,
                  boundary > cursor else { break }
            let untilBoundary = TBStudyClock.nanoseconds(boundary.timeIntervalSince(cursor)) - fraction
            let slice = min(remaining, untilBoundary)
            let key = dayKey(for: cursor)
            let previous = TBStudyClock.nanoseconds(totals[key] ?? 0)
            totals[key] = TBStudyClock.seconds(previous + slice)
            changed[key] = totals[key]
            sinceCheckpointNS += slice
            remaining -= slice
            if slice == untilBoundary {
                flush()
                cursor = boundary
                fraction = 0
            }
        }
        if sinceCheckpointNS >= TBStudyClock.nanoseconds(Self.checkpointInterval) {
            defaults.set(changed, forKey: Self.checkpointKey)
            sinceCheckpointNS = 0
        }
    }

    /// 正常结束、跨日和休眠边界才写回兼容旧版本的完整历史。
    func flush() {
        pruneExpired(relativeTo: clock())
        guard !changed.isEmpty else { return }
        defaults.set(totals, forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.checkpointKey)
        changed.removeAll(keepingCapacity: true)
        sinceCheckpointNS = 0
    }

    /// Clears the local-day total. Other dates stay stored.
    func clear(on date: Date) {
        flush()
        let key = dayKey(for: date)
        totals.removeValue(forKey: key)
        changed.removeValue(forKey: key)
        defaults.set(totals, forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.checkpointKey)
        sinceCheckpointNS = 0
    }

    /// Drops keys older than `retentionDays`, and any malformed keys.
    @discardableResult
    func pruneExpired(relativeTo now: Date) -> Bool {
        let todayStart = calendar.startOfDay(for: now)
        guard let cutoff = calendar.date(
            byAdding: .day,
            value: 1 - Self.retentionDays,
            to: todayStart
        ) else {
            return false
        }
        let cutoffKey = dayKey(for: cutoff)
        var removed = false
        for key in Array(totals.keys) where !Self.isDayKey(key) || key < cutoffKey {
            totals.removeValue(forKey: key)
            changed.removeValue(forKey: key)
            removed = true
        }
        if removed {
            defaults.set(totals, forKey: Self.defaultsKey)
        }
        pruneCheckpoint(cutoffKey: cutoffKey)
        return removed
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

    private func pruneCheckpoint(cutoffKey: String) {
        guard let raw = defaults.dictionary(forKey: Self.checkpointKey) else {
            return
        }
        var kept: [String: Double] = [:]
        for (key, value) in raw {
            guard Self.isDayKey(key), key >= cutoffKey else {
                continue
            }
            if let number = value as? NSNumber {
                kept[key] = number.doubleValue
            }
        }
        if kept.count == raw.count {
            return
        }
        if kept.isEmpty {
            defaults.removeObject(forKey: Self.checkpointKey)
        } else {
            defaults.set(kept, forKey: Self.checkpointKey)
        }
    }

    static func isDayKey(_ key: String) -> Bool {
        guard key.count == 10 else {
            return false
        }
        let chars = Array(key)
        guard chars[4] == "-", chars[7] == "-" else {
            return false
        }
        return chars.enumerated().allSatisfy { index, character in
            index == 4 || index == 7 || character.isNumber
        }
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

struct TBStudyDay: Identifiable {
    let date: Date
    let seconds: TimeInterval
    var id: Date { date }
}
