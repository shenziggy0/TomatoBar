import Foundation
import SwiftState

typealias TBStateMachine = StateMachine<TBStateMachineStates, TBStateMachineEvents>

enum TBStateMachineEvents: EventType {
    case startStop, timerFired, skipRest
}

enum TBStateMachineStates: StateType {
    case idle, work, rest, countUp
}

enum TBTimerMode: String {
    case pomodoro
    case countUp
}

enum TBMenuBarContent: String {
    case timer
    case today
    case hidden
}

/// Elapsed time follows the monotonic clock. Calendar dates only decide which day gets credit.
struct TBInstant {
    let date: Date
    let seconds: TimeInterval
    var samplingWindow: TimeInterval = 0

    static func now() -> Self {
        let before = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        let date = Date()
        let after = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        return Self(date: date, seconds: Double(after) / 1e9, samplingWindow: Double(after - before) / 1e9)
    }

    /// Compare the clocks only to the precision with which we sampled them.
    /// A subsecond clock correction matters when the gap straddles midnight.
    func clockChanged(since origin: Self) -> Bool {
        let skew = date.timeIntervalSince(origin.date) - (seconds - origin.seconds)
        let resolution = date.timeIntervalSinceReferenceDate.ulp + origin.date.timeIntervalSinceReferenceDate.ulp
            + seconds.ulp + origin.seconds.ulp
        return abs(skew) > resolution + samplingWindow + origin.samplingWindow
    }
}

struct TBSessionSettings {
    /// 3.8 stored the inverse setting for count-up only. Leave new installs on pause.
    static func migrateSleepPreference(in defaults: UserDefaults) {
        guard defaults.object(forKey: "countDuringSleep") == nil,
              let excluded = defaults.object(forKey: "excludeCountUpSleep") as? Bool else { return }
        defaults.set(!excluded, forKey: "countDuringSleep")
    }

    var mode: TBTimerMode = .pomodoro
    var work: Int = 25
    var shortRest: Int = 5
    var longRest: Int = 15
    var rounds: Int = 4
    var stopAfterBreak = false
    var countDuringSleep = false
    var overrunLimit: TimeInterval = 60
}

/// Owns the timing rules independently of the menu bar, audio and notification services.
final class TBSession {
    enum Action {
        case startStop, pauseResume, tick, sleep, wake, skipRest(UUID), resetRounds, clearToday(String)
    }

    private let machine = TBStateMachine(state: .idle)
    private let ledger: TBStudyLedger
    private var settings = TBSessionSettings()
    private var last: TBInstant?
    // Calendar placement is independent of the monotonic time credited to study.
    private var calendarOrigin: TBInstant?
    private var duration: TimeInterval = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var paused = false
    private(set) var completed = 0
    private(set) var longBreak = false
    private(set) var id = UUID()
    var state: TBStateMachineStates { machine.state }
    var running: Bool { state != .idle && !paused }
    var studying: Bool { state == .work || state == .countUp }
    private var elapsedNS: Int64 { TBStudyClock.nanoseconds(elapsed) }
    private var durationNS: Int64 { TBStudyClock.nanoseconds(duration) }
    var remaining: TimeInterval { TBStudyClock.seconds(max(0, durationNS - elapsedNS)) }
    var displayTime: String {
        TBDurationFormat.string(from: state == .countUp ? elapsed : ceil(remaining))
    }

    var needsModeConfirmation: Bool { state != .idle || completed > 0 }

    func allowsModeChange(confirmedID: UUID?) -> Bool {
        if let confirmedID { return confirmedID == id }
        return !needsModeConfirmation
    }

    init(ledger: TBStudyLedger) {
        self.ledger = ledger
        machine.addRoutes(event: .startStop, transitions: [.idle => .work]) { [weak self] _ in
            self?.settings.mode == .pomodoro
        }
        machine.addRoutes(event: .startStop, transitions: [.idle => .countUp]) { [weak self] _ in
            self?.settings.mode == .countUp
        }
        machine.addRoutes(event: .startStop, transitions: [
            .work => .idle, .rest => .idle, .countUp => .idle
        ])
        machine.addRoutes(event: .timerFired, transitions: [.work => .rest])
        machine.addRoutes(event: .timerFired, transitions: [.rest => .idle]) { [weak self] _ in
            self?.settings.stopAfterBreak == true
        }
        machine.addRoutes(event: .timerFired, transitions: [.rest => .work]) { [weak self] _ in
            self?.settings.stopAfterBreak == false
        }
        machine.addRoutes(event: .skipRest, transitions: [.rest => .work])
    }

    /// Returns the event that actually changed phase. Stale commands are harmless.
    @discardableResult
    func perform(_ action: Action, at now: TBInstant, settings: TBSessionSettings) -> TBStateMachineEvents? {
        self.settings = settings
        if case .skipRest(let target) = action, state != .rest || target != id { return nil }
        if running { accrue(to: now) }
        // Settle the running interval first. A confirmation from yesterday is stale.
        if case .clearToday(let day) = action, day == ledger.dayKey(for: now.date) {
            ledger.clear(on: now.date)
        }
        defer {
            switch action {
            case .sleep, .wake: ledger.flush()
            default: break
            }
        }
        if case .startStop = action { return transition(.startStop, at: now) }
        if running && state != .countUp && elapsedNS >= durationNS {
            // Manual breaks already end in idle. A late tick is still a natural completion.
            let manualBreak = state == .rest && settings.stopAfterBreak
            let overrun = elapsedNS - durationNS > TBStudyClock.nanoseconds(settings.overrunLimit)
            let event = transition(overrun && !manualBreak ? .startStop : .timerFired, at: now)
            // Expiry may have started a new phase. Apply the original pause, never a toggle.
            if running {
                switch action {
                case .pauseResume: pause()
                case .sleep where !settings.countDuringSleep: pause()
                default: break
                }
            }
            return event
        }
        switch action {
        case .pauseResume where state != .idle:
            if paused {
                // The pause and resume samples bracket the gap more closely
                // than a potentially slow phase-start sample. Keep each
                // comparison's own uncertainty instead of lowering the threshold.
                let gapChanged = last.map { now.clockChanged(since: $0) } ?? false
                if let origin = calendarOrigin,
                   gapChanged || now.clockChanged(since: origin) ||
                   TBStudyClock.calendarPosition(origin.date).fractionNS % 1_000 != 0 {
                    calendarOrigin = now
                }
                // Start credit at resume, never at the retained pause sample.
                last = now
                paused = false
            } else {
                pause()
            }
        case .sleep where running && !settings.countDuringSleep:
            pause()
        case .skipRest:
            return transition(.skipRest, at: now)
        case .resetRounds where state == .idle:
            completed = 0
        default: break
        }
        return nil
    }

    private func pause() {
        paused = true
        // Keep the last sample for clock comparison only. No ticks accrue while paused.
        ledger.flush()
    }

    private func accrue(to now: TBInstant) {
        guard let start = last else { return }
        let delta = max(0, now.seconds - start.seconds)
        let previousNS = elapsedNS
        elapsed += delta
        last = now
        guard studying else { return }

        // Subtract cumulative readings, not rounded tick lengths. The last tick of a
        // completed focus credits exactly the remainder, including after pauses.
        let cap = state == .work ? durationNS : nil
        guard let endNS = TBStudyClock.accrueEnd(anchor: previousNS, now: elapsedNS, cap: cap) else { return }
        // Do not transfer callback jitter into the calendar mapping.
        var origin = calendarOrigin ?? start
        if now.clockChanged(since: origin) {
            // After a clock adjustment locate this slice backwards from the new reading.
            origin = now
            calendarOrigin = now
        }
        let offsetNS = TBStudyClock.nanoseconds(start.seconds - origin.seconds)
        ledger.add(from: origin.date, offsetNS: offsetNS, nanoseconds: endNS - previousNS)
    }

    private func transition(_ event: TBStateMachineEvents, at now: TBInstant) -> TBStateMachineEvents? {
        let previous = state
        guard machine.tryEvent(event) else { return nil }
        if previous == .work || previous == .countUp { ledger.flush() }
        if previous == .work && state == .rest { completed += 1 }
        if previous == .rest && longBreak { completed = 0 }
        // A normal short break ending in idle preserves progress for manual starts.
        if event == .startStop && state == .idle { completed = 0 }
        longBreak = state == .rest && completed >= settings.rounds
        id = UUID()
        paused = false
        elapsed = 0
        last = state == .idle ? nil : now
        calendarOrigin = last
        switch state {
        case .work: duration = TimeInterval(settings.work) * 60
        case .rest: duration = TimeInterval(longBreak ? settings.longRest : settings.shortRest) * 60
        case .idle, .countUp: duration = 0
        }
        return event
    }
}
