import Foundation

// Standalone check compiled by CI (`swiftc TomatoBar/StudyLog.swift Tests/StudyLedgerTests.swift`).
// Not part of the app target. Multi-file swiftc only allows top-level statements in main.swift,
// so the checks run from an explicit entry point.

private func expect(_ condition: Bool, _ message: String) {
    guard condition else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func expectNear(_ value: TimeInterval, _ expected: TimeInterval, _ message: String) {
    expect(abs(value - expected) < 0.001, "\(message): got \(value), expected \(expected)")
}

private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
    var parts = DateComponents()
    parts.calendar = calendar
    parts.timeZone = calendar.timeZone
    parts.year = year
    parts.month = month
    parts.day = day
    parts.hour = hour
    parts.minute = minute
    parts.second = second
    return calendar.date(from: parts)!
}

private var suites: [String] = []

private func makeLedger(now: Date = date(2026, 12, 9, 12, 0, 0)) -> TBStudyLedger {
    let name = "TBStudyLedgerTests.\(UUID().uuidString)"
    suites.append(name)
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return TBStudyLedger(defaults: defaults, calendar: calendar) { now }
}

@main
struct StudyLedgerTestMain {
    static func main() {
        defer {
            for name in suites {
                UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
            }
        }
        let ledger = makeLedger()
        let day = date(2026, 12, 8, 0, 0, 0)

        ledger.add(from: date(2026, 12, 8, 9, 0, 0), to: date(2026, 12, 8, 9, 10, 0))
        expectNear(ledger.seconds(on: day), 600, "partial work interval stores time actually spent")
        expectNear(ledger.seconds(on: date(2026, 12, 9, 0, 0, 0)), 0, "other days stay empty")

        ledger.add(from: date(2026, 12, 8, 10, 0, 0), to: date(2026, 12, 8, 10, 25, 0))
        expectNear(ledger.seconds(on: day), 600 + 1500, "later sessions accumulate on the same day")

        let crossing = makeLedger()
        crossing.add(from: date(2026, 12, 8, 23, 50, 0), to: date(2026, 12, 9, 0, 10, 0))
        expectNear(crossing.seconds(on: date(2026, 12, 8, 12, 0, 0)), 600, "pre-midnight portion")
        expectNear(crossing.seconds(on: date(2026, 12, 9, 12, 0, 0)), 600, "post-midnight portion")

        let noop = makeLedger()
        let instant = date(2026, 12, 8, 8, 0, 0)
        noop.add(from: instant, to: instant)
        noop.add(from: instant, to: instant.addingTimeInterval(-5))
        expectNear(noop.seconds(on: day), 0, "empty or reversed spans add nothing")

        let reloaded = TBStudyLedger(defaults: ledger.defaults, calendar: calendar) {
            date(2026, 12, 9, 12, 0, 0)
        }
        expectNear(reloaded.seconds(on: day), 2100, "totals survive a new UserDefaults read")

        let anchor = date(2026, 12, 8, 9, 0, 0)
        let cap = anchor.addingTimeInterval(25 * 60)
        let early = TBStudyClock.accrueEnd(
            anchor: anchor,
            now: anchor.addingTimeInterval(10 * 60),
            cap: cap
        )
        expect(early == anchor.addingTimeInterval(10 * 60), "manual stop credits time spent")
        let late = TBStudyClock.accrueEnd(anchor: anchor, now: cap.addingTimeInterval(30), cap: cap)
        expect(late == cap, "overrun does not credit past the scheduled work end")
        let openEnded = TBStudyClock.accrueEnd(
            anchor: anchor,
            now: anchor.addingTimeInterval(90 * 60),
            cap: nil
        )
        expect(openEnded == anchor.addingTimeInterval(90 * 60), "count-up has no cap")
        expect(
            TBStudyClock.accrueEnd(anchor: anchor, now: anchor, cap: cap) == nil,
            "zero-length span is skipped"
        )

        expect(TBDurationFormat.string(from: 0) == "00:00", "zero duration")
        expect(TBDurationFormat.string(from: 65) == "01:05", "padded minutes")
        expect(TBDurationFormat.string(from: 3599.9) == "59:59", "floor partial seconds")
        expect(TBDurationFormat.string(from: 3600) == "1:00:00", "hours")
        expect(TBDurationFormat.string(from: 3661.7) == "1:01:01", "hours minutes seconds")

        checkCheckpoints()
        checkSleepAndMidnight()
        checkWeekAcrossDST()
        checkClearToday()
        checkPruneExpiredDays()
        print("StudyLedger tests passed")
    }

    private static func checkCheckpoints() {
        let defaults = makeLedger().defaults
        let start = date(2026, 12, 8, 10, 0, 0)
        let key = "2026-12-08"
        let oldTotals = ["2026-12-07": 5400.0, key: 100.0]
        defaults.set(oldTotals, forKey: TBStudyLedger.defaultsKey)
        let ledger = TBStudyLedger(defaults: defaults, calendar: calendar) {
            date(2026, 12, 9, 12, 0, 0)
        }
        for second in 1...49 {
            let end = start.addingTimeInterval(Double(second))
            ledger.add(from: end.addingTimeInterval(-1), to: end)
            expectNear(ledger.seconds(on: end), 100 + Double(second), "实时累计")
            let history = defaults.dictionary(forKey: TBStudyLedger.defaultsKey) as? [String: Double]
            expect(history == oldTotals, "普通计时不写整份历史")
            let checkpoint = defaults.dictionary(forKey: TBStudyLedger.checkpointKey) as? [String: Double]
            let expected = second < 15 ? nil : [key: 100.0 + Double(second / 15 * 15)]
            expect(checkpoint == expected, "每 15 秒只保存当前日期")
        }
        // 仅读取实际写入的检查点，不把重启之前的空闲时间计入学习时长。
        let recovered = TBStudyLedger(defaults: defaults, calendar: calendar) {
            date(2026, 12, 9, 12, 0, 0)
        }
        expectNear(recovered.seconds(on: start), 145, "异常退出恢复到上次检查点")
        expect(defaults.object(forKey: TBStudyLedger.checkpointKey) == nil, "已恢复的检查点会清除")
        recovered.add(from: start, to: start.addingTimeInterval(2.5))
        recovered.flush()
        recovered.flush()
        defaults.set([key: 145.0], forKey: TBStudyLedger.checkpointKey)
        let reloaded = TBStudyLedger(defaults: defaults, calendar: calendar) {
            date(2026, 12, 9, 12, 0, 0)
        }
        expectNear(reloaded.seconds(on: start), 147.5, "重复恢复旧检查点不增减时长")
        expectNear(reloaded.seconds(on: start.addingTimeInterval(-86400)), 5400, "历史记录不受影响")
    }

    private static func checkWeekAcrossDST() {
        let original = calendar
        defer { calendar = original }
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let ledger = makeLedger(now: date(2026, 3, 9, 12, 0, 0))
        ledger.add(from: date(2026, 3, 7, 23, 59, 50), to: date(2026, 3, 9, 0, 0, 10))
        let days = ledger.week(ending: date(2026, 3, 9, 0, 1, 0))
        expect(days.map { calendar.component(.day, from: $0.date) } == [3, 4, 5, 6, 7, 8, 9], "七天按本地日历排列")
        let expectedSeconds: [TimeInterval] = [0, 0, 0, 0, 10, 23 * 3600, 10]
        expect(days.map(\.seconds) == expectedSeconds, "夏令时跨日按实际秒数统计")
    }

    private static func checkSleepAndMidnight() {
        let ledger = makeLedger()
        let start = date(2026, 12, 8, 23, 59, 50)
        let sleep = start.addingTimeInterval(4)
        let wake = start.addingTimeInterval(7200)
        ledger.add(from: start, to: sleep)
        ledger.flush()
        let afterSleep = ledger.defaults.dictionary(forKey: TBStudyLedger.defaultsKey) as? [String: Double]
        expect(afterSleep == ["2026-12-08": 4], "休眠前保存未满检查点的时长")
        let cap = start.addingTimeInterval(18)
        let end = TBStudyClock.accrueEnd(anchor: sleep, now: wake, cap: cap)!
        ledger.add(from: sleep, to: end)
        let midnight = ledger.defaults.dictionary(forKey: TBStudyLedger.defaultsKey) as? [String: Double]
        expect(midnight == ["2026-12-08": 10], "跨日立即保存前一天")
        ledger.flush()
        let afterWake = TBStudyLedger(defaults: ledger.defaults, calendar: calendar) {
            date(2026, 12, 9, 12, 0, 0)
        }
        expectNear(afterWake.seconds(on: start), 10, "睡眠中跨午夜")
        expectNear(afterWake.seconds(on: wake), 8, "番茄钟不计入计划结束后的睡眠")
        let countUp = makeLedger()
        countUp.add(from: sleep, to: TBStudyClock.accrueEnd(anchor: sleep, now: wake, cap: nil)!)
        countUp.flush()
        expectNear(countUp.seconds(on: start), 6, "正计时睡眠跨日保留前日片段")
        expectNear(countUp.seconds(on: wake), 7190, "正计时补齐休眠期间丢失的计时")
    }

    private static func checkClearToday() {
        let ledger = makeLedger()
        let today = date(2026, 12, 9, 8, 0, 0)
        let yesterday = date(2026, 12, 8, 8, 0, 0)
        ledger.add(from: yesterday, to: yesterday.addingTimeInterval(600))
        ledger.add(from: today, to: today.addingTimeInterval(300))
        expect(ledger.defaults.object(forKey: TBStudyLedger.checkpointKey) != nil, "clear starts with a pending checkpoint")
        ledger.clear(on: today)
        expectNear(ledger.seconds(on: today), 0, "clearing today zeros the local-day total")
        expectNear(ledger.seconds(on: yesterday), 600, "clearing today keeps other days")
        expect(ledger.week(ending: today).suffix(2).map(\.seconds) == [600, 0], "weekly chart reflects cleared day")
        let reloaded = TBStudyLedger(defaults: ledger.defaults, calendar: calendar) {
            date(2026, 12, 9, 12, 0, 0)
        }
        expectNear(reloaded.seconds(on: today), 0, "cleared today stays empty after reload")
        expectNear(reloaded.seconds(on: yesterday), 600, "other days survive the clear")
        expect(ledger.defaults.object(forKey: TBStudyLedger.checkpointKey) == nil, "clear drops the checkpoint")
    }

    private static func checkPruneExpiredDays() {
        let name = "TBStudyLedgerTests.\(UUID().uuidString)"
        suites.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let now = date(2026, 12, 9, 12, 0, 0)
        defaults.set(
            [
                "2026-09-10": 100.0, // older than 90 days before 2026-12-09
                "2026-09-11": 200.0, // cutoff day: 90th day counting today
                "2026-12-08": 300.0,
                "2026-12-09": 400.0,
                "not-a-day": 50.0,
            ],
            forKey: TBStudyLedger.defaultsKey
        )
        defaults.set(
            ["2026-09-10": 100.0, "2026-12-09": 400.0],
            forKey: TBStudyLedger.checkpointKey
        )
        let ledger = TBStudyLedger(defaults: defaults, calendar: calendar) { now }
        expectNear(ledger.seconds(on: date(2026, 9, 10, 0, 0, 0)), 0, "days older than the retention window are dropped")
        expectNear(ledger.seconds(on: date(2026, 9, 11, 0, 0, 0)), 200, "the oldest retained day stays")
        expectNear(ledger.seconds(on: date(2026, 12, 8, 0, 0, 0)), 300, "recent history stays")
        expectNear(ledger.seconds(on: now), 400, "today stays")
        let stored = defaults.dictionary(forKey: TBStudyLedger.defaultsKey) ?? [:]
        expect(stored["not-a-day"] == nil, "malformed keys are dropped")
        expect(stored["2026-09-10"] == nil, "expired history is removed from UserDefaults")
        let checkpoint = defaults.dictionary(forKey: TBStudyLedger.checkpointKey)
        expect(checkpoint == nil, "recovered checkpoint is cleared after merge")

        ledger.add(from: now, to: now.addingTimeInterval(20))
        ledger.flush()
        expectNear(ledger.seconds(on: now), 420, "flush keeps writing today after prune")
        expect(TBStudyLedger.isDayKey("2026-12-09"), "canonical day keys are accepted")
        expect(!TBStudyLedger.isDayKey("2026/12/09"), "other key shapes are rejected")
    }
}
