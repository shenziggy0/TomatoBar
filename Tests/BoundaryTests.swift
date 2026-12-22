import Foundation

@main
struct BoundaryTests {
    static func main() {
        let suite = "TBBoundaryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var failures = 0
        func check(_ ok: Bool, _ context: String) {
            if !ok {
                failures += 1
                print("FAIL: \(context)")
            }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        func freshLedger(on date: Date = base) -> TBStudyLedger {
            defaults.removePersistentDomain(forName: suite)
            return TBStudyLedger(defaults: defaults, calendar: calendar) { date }
        }
        func instant(_ seconds: Double) -> TBInstant {
            TBInstant(date: base.addingTimeInterval(seconds), seconds: seconds)
        }

        let config = TBSessionSettings(work: 1, shortRest: 1)
        for offset in [59.99, 60.0, 60.25] {
            for tickFirst in [false, true] {
                let ledger = freshLedger()
                let session = TBSession(ledger: ledger)
                session.perform(.startStop, at: instant(0), settings: config)
                session.perform(.tick, at: instant(60), settings: config)
                let boundary = instant(60 + offset)
                let actions: [TBSession.Action] = tickFirst ? [.tick, .pauseResume] : [.pauseResume, .tick]
                for action in actions { session.perform(action, at: boundary, settings: config) }
                session.perform(.tick, at: instant(140), settings: config)
                let context = "rest \(offset)s, tickFirst=\(tickFirst)"
                check(session.paused && !session.running && ledger.seconds(on: base) == 60, context)
                if offset < 60 {
                    check(session.state == .rest && abs(session.remaining - 0.01) < 1e-8, context + " rest")
                } else {
                    check(session.state == .work && session.remaining == 60, context + " work")
                }
                session.perform(.pauseResume, at: instant(141), settings: config)
                check(session.running, context + " resume")
            }
        }
        let manual = TBSessionSettings(work: 1, shortRest: 1, rounds: 2, stopAfterBreak: true)
        let cycle = TBSession(ledger: freshLedger())
        cycle.perform(.startStop, at: instant(0), settings: manual)
        cycle.perform(.tick, at: instant(60), settings: manual)
        cycle.perform(.tick, at: instant(181), settings: manual)
        check(cycle.state == .idle && cycle.completed == 1, "manual short break overrun: \(cycle.completed)")
        cycle.perform(.startStop, at: instant(190), settings: manual)
        cycle.perform(.tick, at: instant(250), settings: manual)
        check(cycle.longBreak, "manual next break must be long")
        cycle.perform(.tick, at: instant(1300), settings: manual)
        check(cycle.state == .idle && cycle.completed == 0, "long break overrun resets rounds")

        // Different sub-second scheduling jitter, all ending in a complete 15-minute interval.
        let focus = TBSessionSettings(work: 15)
        for seed in 1...27 {
            let ledger = freshLedger()
            let session = TBSession(ledger: ledger)
            session.perform(.startStop, at: instant(0), settings: focus)
            for second in 1..<900 {
                let jitter = Double((second * seed) % 31) * 0.0000109
                session.perform(.tick, at: instant(Double(second) + jitter), settings: focus)
            }
            session.perform(.tick, at: instant(seed % 2 == 0 ? 900 : 900.25), settings: focus)
            let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { base }.seconds(on: base)
            let percent = TBDurationFormat.goalPercent(saved, goalMinutes: 15)
            let label = TBDurationFormat.string(from: saved)
            check(session.state == .rest && saved == 900 && label == "15:00" && percent == 100,
                  "focus \(seed): \(saved) s, \(label), \(percent)%")
        }

        // A real early stop must not be rounded up to compensate for an incomplete timer.
        for stop in [0.125, 123.456789, 899.99, 899.999999] {
            let ledger = freshLedger()
            let session = TBSession(ledger: ledger)
            session.perform(.startStop, at: instant(0), settings: focus)
            session.perform(.tick, at: instant(stop / 3), settings: focus)
            session.perform(.startStop, at: instant(stop), settings: focus)
            let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { base }.seconds(on: base)
            check(saved == stop && session.state == .idle, "early stop \(stop) saved \(saved)")
            if stop > 899 {
                check(TBDurationFormat.string(from: saved) == "14:59" &&
                      TBDurationFormat.goalPercent(saved, goalMinutes: 15) == 99, "early display \(stop)")
            }
        }
        let resumedLedger = freshLedger()
        let resumed = TBSession(ledger: resumedLedger)
        resumed.perform(.startStop, at: instant(0), settings: focus)
        resumed.perform(.pauseResume, at: instant(123.456789), settings: focus)
        resumed.perform(.pauseResume, at: instant(153.456789), settings: focus)
        resumed.perform(.tick, at: instant(930), settings: focus)
        check(resumed.state == .rest && resumedLedger.seconds(on: base) == 900, "resumed focus")
        check(TBDurationFormat.goalPercent(261, goalMinutes: 15) == 29, "exact percent boundary")
        check(TBDurationFormat.goalPercent(900, goalMinutes: 0) == 0, "disabled goal")

        for (zone, year, month, day) in [("America/Santiago", 2024, 9, 8), ("America/Sao_Paulo", 2018, 11, 4)] {
            calendar.timeZone = TimeZone(identifier: zone)!
            func local(_ d: Int, _ h: Int, _ m: Int, _ s: Int) -> Date {
                calendar.date(from: DateComponents(year: year, month: month, day: d, hour: h, minute: m, second: s))!
            }
            let start = local(day - 1, 23, 59, 50)
            let first = local(day, 1, 0, 0)
            let next = local(day + 1, 0, 0, 0)
            let end = next.addingTimeInterval(10)
            let ledger = freshLedger(on: end)
            ledger.add(from: start, to: end)
            let parts = [start, first, next].map { ledger.seconds(on: $0) }
            check(parts == [10, 82800, 10], "\(zone) split \(parts)")
            ledger.flush()
            let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { end }
            check(saved.week(ending: end).suffix(3).map(\.seconds) == [10, 82800, 10], "\(zone) week")
            let short = freshLedger(on: end)
            short.add(from: next.addingTimeInterval(-0.25), to: next.addingTimeInterval(0.75))
            check(short.seconds(on: first) == 0.25 && short.seconds(on: next) == 0.75, "\(zone) fractional split")
        }
        checkMidnight(defaults: defaults, suite: suite, check: check)
        checkSamplingWindow(defaults: defaults, suite: suite, check: check)
        guard failures == 0 else { print("\(failures) boundary checks failed"); exit(1) }
        print("Boundary tests passed")
    }

    private static func checkSamplingWindow(defaults: UserDefaults, suite: String, check: (Bool, String) -> Void) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let midnight = ISO8601DateFormatter().date(from: "2024-09-09T00:00:00+08:00")!
        let settings = TBSessionSettings(work: 30)
        func verify(initialWindow: Double, correction: Double, resumeLag: Double = 0) {
            defaults.removePersistentDomain(forName: suite)
            let ledger = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
            let session = TBSession(ledger: ledger)
            func send(_ action: TBSession.Action, wall: Double, monotonic: Double, window: Double = 0) {
                let sample = TBInstant(date: midnight + wall, seconds: 100_000 + monotonic, samplingWindow: window)
                session.perform(action, at: sample, settings: settings)
            }
            send(.startStop, wall: -960, monotonic: -960, window: initialWindow)
            send(.pauseResume, wall: -60, monotonic: -60)
            send(.pauseResume, wall: -resumeLag, monotonic: -correction, window: resumeLag * 2)
            send(.tick, wall: 1, monotonic: 1 - correction)
            send(.tick, wall: 900, monotonic: 900 - correction)
            let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
            let pair = [midnight - 1, midnight].map { saved.seconds(on: $0) }
            let context = "window=\(initialWindow) correction=\(correction) lag=\(resumeLag) -> \(pair)"
            check(pair == [900, 900] && session.state == .rest, context)
            check(pair.reduce(0, +) == 1800, context + " total")
            check(pair.allSatisfy { TBDurationFormat.string(from: $0) == "15:00" &&
                TBDurationFormat.goalPercent($0, goalMinutes: 15) == 100 }, context + " display")
        }
        for window in [0, 0.00005, 0.0005, 0.001, 0.002] {
            for shift in [-0.5, -0.001, 0, 0.001, 0.5] {
                verify(initialWindow: window, correction: shift)
            }
        }
        // No correction: the wall read happened 1 ms before the end of a 2 ms sample.
        verify(initialWindow: 0, correction: 0, resumeLag: 0.001)
    }

    private static func checkMidnight(defaults: UserDefaults, suite: String, check: (Bool, String) -> Void) {
        // Include both sides of days whose first local time is 01:00.
        for (zone, start) in [
            ("Asia/Shanghai", "2024-09-08T23:45:00+08:00"),
            ("America/Santiago", "2024-09-07T23:45:00-04:00"),
            ("America/Santiago", "2024-09-08T23:45:00-03:00"),
            ("America/Sao_Paulo", "2018-11-03T23:45:00-03:00"),
            ("America/Sao_Paulo", "2018-11-04T23:45:00-02:00")
        ] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            let base = ISO8601DateFormatter().date(from: start)!
            let midnight = base.addingTimeInterval(900)
            check(!calendar.isDate(base, inSameDayAs: midnight), "fixture boundary \(start)")
            func verify(minutes: Int, delay: Double, stopNS: Int64? = nil) {
                defaults.removePersistentDomain(forName: suite)
                let ledger = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
                let session = TBSession(ledger: ledger)
                let settings = TBSessionSettings(work: minutes)
                func send(_ action: TBSession.Action, _ t: Double) {
                    session.perform(action, at: TBInstant(date: base + t, seconds: 100_000 + t), settings: settings)
                }
                send(.startStop, 0)
                let expected = stopNS ?? Int64(minutes * 60) * 1_000_000_000
                let end = Double(expected) / 1e9
                for i in 1...(minutes * 60) where Double(i) + delay < end {
                    send(.tick, Double(i) + delay)
                }
                if stopNS != nil {
                    send(.startStop, end)
                } else {
                    send(.tick, minutes == 15 ? end : end + delay)
                }
                let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
                let a = saved.seconds(on: base)
                let b = saved.seconds(on: midnight)
                let before = min(expected, 900_000_000_000)
                let context = "\(start) \(delay)s delay, \(expected)ns -> \(a), \(b)"
                check(a == Double(before) / 1e9 && b == Double(expected - before) / 1e9, context)
                check(TBStudyClock.nanoseconds(a) + TBStudyClock.nanoseconds(b) == expected,
                      context + " conservation")
                for seconds in [a, b] where seconds > 899 {
                    let complete = seconds == 900
                    check(TBDurationFormat.string(from: seconds) == (complete ? "15:00" : "14:59")
                          && TBDurationFormat.goalPercent(seconds, goalMinutes: 15) == (complete ? 100 : 99),
                          context + " display")
                }
            }
            for delay in [0.001, 0.002, 0.017] {
                verify(minutes: 15, delay: delay)
                verify(minutes: 30, delay: delay)
            }
            // Date can represent both instants as midnight. The monotonic clock distinguishes them.
            for ns in [899_999_999_999, 900_000_000_000, 900_000_000_001, 1_799_999_999_999] as [Int64] {
                verify(minutes: 30, delay: 0.001, stopNS: ns)
            }

            // A paused minute must not reintroduce a fractional callback date as the origin.
            defaults.removePersistentDomain(forName: suite)
            let ledger = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
            let session = TBSession(ledger: ledger)
            let events: [(Double, TBSession.Action)] = [
                (0, .startStop), (10.001, .pauseResume), (70.001, .pauseResume),
                (959.001, .tick), (960.001, .tick), (1860.001, .tick)
            ]
            for (t, action) in events {
                session.perform(action, at: TBInstant(date: base - 60 + t, seconds: 100_000 + t),
                                settings: TBSessionSettings(work: 30))
            }
            check(ledger.seconds(on: base) == 900 && ledger.seconds(on: midnight) == 900,
                  "\(start) paused minute across delayed ticks")

            // Wall times are relative to the known local day boundary. A clock
            // adjustment occurs entirely inside the pause, never during study.
            func checkResume(tail: Double, shift: Double, resume: Double, sleep: Bool = false,
                             early: Double = 0) {
                defaults.removePersistentDomain(forName: suite)
                let log = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
                let timer = TBSession(ledger: log)
                let settings = TBSessionSettings(work: 30)
                func send(_ wall: Double, _ action: TBSession.Action, correction: Double = 0) {
                    let at = TBInstant(date: midnight + wall, seconds: 100_000 + (wall - correction))
                    timer.perform(action, at: at, settings: settings)
                }
                send(-960 - tail, .startStop)
                send(-61.017 - tail, .tick)
                send(-60 - tail, sleep ? .sleep : .pauseResume)
                if sleep { send(resume, .wake, correction: shift) }
                send(resume, .pauseResume, correction: shift)
                for t in [0.001, 1.017, 898.997] { send(resume + t, .tick, correction: shift) }
                send(resume + 900 - early, early == 0 ? .tick : .startStop, correction: shift)

                let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
                let pair = [base, midnight].map { saved.seconds(on: $0) }
                let before = max(0, -resume)
                let context = "\(start) tail=\(tail) shift=\(shift) resume=\(resume) early=\(early) -> \(pair)"
                let ns = pair.map(TBStudyClock.nanoseconds)
                check(ns == [900 + before, 900 - before - early].map(TBStudyClock.nanoseconds), context)
                check(ns.reduce(0, +) == TBStudyClock.nanoseconds(1800 - early), context + " total")
                let full = before == 0 && early == 0
                check(TBDurationFormat.string(from: pair[1]) == (full ? "15:00" : "14:59")
                      && TBDurationFormat.goalPercent(pair[1], goalMinutes: 15) == (full ? 100 : 99),
                      context + " display")
            }
            for shift in [-0.5, 0, 0.001, 0.5, 1] {
                checkResume(tail: 0, shift: shift, resume: 0)
                checkResume(tail: 0.001, shift: shift, resume: 0)
            }
            for resume in [-0.001, 0, 0.001, 1] {
                checkResume(tail: 0.001, shift: 0.5, resume: resume, sleep: true)
            }
            checkResume(tail: 0, shift: 0, resume: -0.000000001)
            checkResume(tail: 0.001, shift: 0, resume: -0.000000001)
            checkResume(tail: 0.123456789, shift: 0, resume: 0)
            checkResume(tail: 0.001, shift: 0.5, resume: 0, early: 0.000000001)

            defaults.removePersistentDomain(forName: suite)
            let lastMillisecond = TBStudyLedger(defaults: defaults, calendar: calendar) { midnight }
            lastMillisecond.add(from: midnight - 0.001, to: midnight)
            check(lastMillisecond.seconds(on: base) == 0.001 && lastMillisecond.seconds(on: midnight) == 0,
                  "\(start) exact midnight endpoint")
        }
    }
}
