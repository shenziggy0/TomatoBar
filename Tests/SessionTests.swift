import Foundation

@main
struct SessionTests {
    static func main() {
        let name = "TBSessionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        TBSessionSettings.migrateSleepPreference(in: defaults)
        precondition(defaults.object(forKey: "countDuringSleep") == nil)
        for excluded in [false, true] {
            defaults.removeObject(forKey: "countDuringSleep")
            defaults.set(excluded, forKey: "excludeCountUpSleep")
            TBSessionSettings.migrateSleepPreference(in: defaults)
            precondition(defaults.object(forKey: "countDuringSleep") as? Bool == !excluded)
            defaults.set(excluded, forKey: "countDuringSleep")
            TBSessionSettings.migrateSleepPreference(in: defaults)
            precondition(defaults.bool(forKey: "countDuringSleep") == excluded)
        }
        let ledger = TBStudyLedger(defaults: defaults, calendar: calendar) { base }
        let session = TBSession(ledger: ledger)
        var config = TBSessionSettings(work: 1, shortRest: 1, longRest: 2, stopAfterBreak: true)
        var t: Double = 0
        var wall: Double = 0
        func send(_ action: TBSession.Action, after delta: Double = 0) {
            t += delta
            wall += delta
            session.perform(action, at: TBInstant(date: base.addingTimeInterval(wall), seconds: t), settings: config)
        }
        func checkTotal(_ seconds: Double) {
            precondition(abs(ledger.seconds(on: base) - seconds) < 0.001)
        }

        precondition(session.allowsModeChange(confirmedID: nil))
        // Manual cycles must still reach the fourth, longer break.
        for round in 1...4 {
            send(.startStop)
            precondition(session.state == .work && session.displayTime == "01:00")
            let working = session.id
            precondition(!session.allowsModeChange(confirmedID: nil))
            precondition(session.allowsModeChange(confirmedID: working))
            send(.tick, after: 60)
            precondition(!session.allowsModeChange(confirmedID: working))
            precondition(session.state == .rest && session.completed == round)
            precondition(session.longBreak == (round == 4))
            precondition(session.remaining == (round == 4 ? 120 : 60))
            send(.tick, after: session.remaining)
            precondition(session.state == .idle && session.completed == round % 4)
            precondition(session.needsModeConfirmation == (round != 4))
            checkTotal(Double(round * 60))
        }
        send(.startStop)
        send(.pauseResume, after: 15)
        send(.tick, after: 300)
        precondition(session.paused && session.displayTime == "00:45")
        checkTotal(255)
        send(.pauseResume)
        send(.sleep, after: 5)
        send(.wake, after: 7200)
        precondition(session.paused && session.remaining == 40)
        checkTotal(260)
        send(.pauseResume)
        send(.tick, after: 40)
        let old = session.id
        send(.pauseResume, after: 4)
        send(.pauseResume, after: 180)
        precondition(session.remaining == 56)
        send(.skipRest(old))
        precondition(session.state == .work && session.completed == 1)
        send(.tick, after: 60)
        send(.skipRest(old))
        precondition(session.state == .rest && session.completed == 2)
        send(.tick, after: 60)
        send(.resetRounds)
        precondition(session.completed == 0)
        checkTotal(360)

        config.stopAfterBreak = false
        send(.startStop)
        send(.tick, after: 60)
        send(.tick, after: 60)
        precondition(session.state == .work && session.completed == 1)
        send(.startStop, after: 5)
        precondition(session.state == .idle && session.completed == 0)
        checkTotal(425)

        config.mode = .countUp
        send(.startStop)
        send(.sleep, after: 5)
        send(.wake, after: 3600)
        precondition(session.paused && session.elapsed == 5)
        send(.pauseResume)
        wall += 3600
        send(.tick, after: 10)
        wall -= 3600
        send(.tick, after: 10)
        send(.startStop)
        checkTotal(450)
        config.countDuringSleep = true
        send(.startStop)
        send(.sleep, after: 1)
        send(.wake, after: 3600)
        precondition(session.running && session.displayTime == "1:00:01")
        send(.startStop)
        checkTotal(4051)
        config.mode = .pomodoro
        send(.startStop)
        send(.sleep, after: 10)
        send(.wake, after: 3600)
        precondition(session.state == .idle)
        checkTotal(4111)

        // Resume after midnight without attributing the intervening hours to either day.
        config.mode = .countUp
        config.countDuringSleep = false
        wall = 15 * 3600 - 10
        send(.startStop)
        send(.sleep, after: 5)
        send(.wake, after: 300)
        send(.pauseResume)
        send(.startStop, after: 7)
        let week = ledger.week(ending: base.addingTimeInterval(86400))
        precondition(week.count == 7 && week.map(\.seconds) == [0, 0, 0, 0, 0, 4116, 7])
        let nextDay = base.addingTimeInterval(86400)
        send(.startStop)
        send(.clearToday(ledger.dayKey(for: base)), after: 12)
        precondition(ledger.seconds(on: nextDay) == 19)
        send(.clearToday(ledger.dayKey(for: nextDay)), after: 4)
        precondition(session.running && session.elapsed == 16 && ledger.seconds(on: nextDay) == 0)
        send(.pauseResume, after: 3)
        send(.sleep, after: 10)
        send(.wake, after: 300)
        precondition(session.paused && session.elapsed == 19)
        precondition(ledger.seconds(on: nextDay) == 3)
        send(.clearToday(ledger.dayKey(for: nextDay)))
        send(.pauseResume)
        send(.startStop, after: 8)
        let saved = TBStudyLedger(defaults: defaults, calendar: calendar) { nextDay }
        precondition(saved.seconds(on: nextDay) == 8 && saved.seconds(on: base) == 4116)
        // Exercise the production clock and persistence without an app or a UI.
        let current = TBStudyLedger(defaults: defaults, calendar: calendar)
        let live = TBSession(ledger: current)
        let before = TBInstant.now()
        live.perform(.startStop, at: before, settings: config)
        Thread.sleep(forTimeInterval: 0.05)
        let after = TBInstant.now()
        live.perform(.pauseResume, at: after, settings: config)
        precondition(live.paused && live.elapsed > 0 && live.elapsed == after.seconds - before.seconds)
        precondition(!live.allowsModeChange(confirmedID: nil))
        let reloaded = TBStudyLedger(defaults: defaults, calendar: calendar)
        precondition(abs(reloaded.seconds(on: after.date) - current.seconds(on: after.date)) < 0.001)
        print("Session tests passed")
    }
}
