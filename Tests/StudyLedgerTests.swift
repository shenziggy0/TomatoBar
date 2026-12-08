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

private func makeLedger() -> TBStudyLedger {
    let name = "TBStudyLedgerTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return TBStudyLedger(defaults: defaults, calendar: calendar)
}

@main
struct StudyLedgerTestMain {
    static func main() {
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

        let reloaded = TBStudyLedger(defaults: ledger.defaults, calendar: calendar)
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

        print("StudyLedger tests passed")
    }
}
