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

    /// Count-up may omit sleep from the study total. Pomodoro always keeps the
    /// existing wall-clock accrual, still capped at the scheduled work end.
    static func shouldAccrueCountUpSleep(excludeSleep: Bool) -> Bool {
        !excludeSleep
    }
}

/// In-memory count-up clock. Pause freezes elapsed time; resume continues from
/// the frozen value. Sleep can optionally freeze the same way so lid-close
/// time is left out of both the display and the study total.
struct TBCountUpSession: Equatable {
    private(set) var accumulated: TimeInterval = 0
    private(set) var runningSince: Date?
    private(set) var isActive = false
    private(set) var frozenForSleep = false

    var isRunning: Bool {
        isActive && runningSince != nil
    }

    var isPaused: Bool {
        isActive && runningSince == nil && !frozenForSleep
    }

    mutating func start(at now: Date) {
        accumulated = 0
        runningSince = now
        isActive = true
        frozenForSleep = false
    }

    mutating func pause(at now: Date) {
        guard isRunning, let start = runningSince else {
            return
        }
        accumulated += max(0, now.timeIntervalSince(start))
        runningSince = nil
        frozenForSleep = false
    }

    mutating func resume(at now: Date) {
        guard isActive, runningSince == nil, !frozenForSleep else {
            return
        }
        runningSince = now
    }

    mutating func stop() {
        accumulated = 0
        runningSince = nil
        isActive = false
        frozenForSleep = false
    }

    func elapsed(at now: Date) -> TimeInterval {
        guard isActive else {
            return 0
        }
        if let start = runningSince {
            return accumulated + max(0, now.timeIntervalSince(start))
        }
        return accumulated
    }

    /// Freezes a running count-up at `now` when sleep should be excluded.
    /// A session the user already paused stays paused.
    mutating func willSleep(at now: Date, excludeSleep: Bool) {
        guard excludeSleep, isRunning else {
            return
        }
        pause(at: now)
        frozenForSleep = true
    }

    /// Continues a count-up that was frozen for excluded sleep.
    mutating func didWake(at now: Date, excludeSleep: Bool) {
        guard excludeSleep, frozenForSleep else {
            return
        }
        frozenForSleep = false
        runningSince = now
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
    private var sinceCheckpoint: TimeInterval = 0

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
        pruneExpired(relativeTo: clock())
        guard !changed.isEmpty else { return }
        defaults.set(totals, forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.checkpointKey)
        changed.removeAll(keepingCapacity: true)
        sinceCheckpoint = 0
    }

    /// Clears the local-day total. Other dates stay stored.
    func clear(on date: Date) {
        flush()
        let key = dayKey(for: date)
        totals.removeValue(forKey: key)
        changed.removeValue(forKey: key)
        defaults.set(totals, forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.checkpointKey)
        sinceCheckpoint = 0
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
