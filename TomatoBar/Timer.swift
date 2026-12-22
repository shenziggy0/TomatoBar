import KeyboardShortcuts
import SwiftUI

class TBTimer: ObservableObject {
    @AppStorage("stopAfterBreak") var stopAfterBreak = false { willSet { objectWillChange.send() } }
    @AppStorage("workIntervalLength") var workIntervalLength = 25 { willSet { objectWillChange.send() } }
    @AppStorage("shortRestIntervalLength") var shortRestIntervalLength = 5 { willSet { objectWillChange.send() } }
    @AppStorage("longRestIntervalLength") var longRestIntervalLength = 15 { willSet { objectWillChange.send() } }
    @AppStorage("workIntervalsInSet") var workIntervalsInSet = 4 { willSet { objectWillChange.send() } }
    @AppStorage("timerMode") var timerMode: TBTimerMode = .pomodoro { willSet { objectWillChange.send() } }
    @AppStorage("menuBarContent") var menuBarContent: TBMenuBarContent = .timer { willSet { objectWillChange.send() } }
    // This preference is "hidden"
    @AppStorage("overrunTimeLimit") var overrunTimeLimit = -60.0

    @AppStorage("countDuringSleep") var countDuringSleep = false { willSet { objectWillChange.send() } }
    @AppStorage("dailyGoalMinutes") var dailyGoalMinutes = 0 { willSet { objectWillChange.send() } }

    let player = TBPlayer()
    let session: TBSession
    let notifications = TBNotificationCenter()
    private let ledger: TBStudyLedger
    private var ticker: DispatchSourceTimer?
    private var dayTimer: Timer?
    @Published private(set) var notificationsDisabled = false
    var todayStudySeconds: TimeInterval { ledger.seconds(on: Date()) }
    var todayKey: String { ledger.dayKey(for: Date()) }
    var week: [TBStudyDay] { ledger.week(ending: Date()) }

    private var settings: TBSessionSettings {
        TBSessionSettings(mode: timerMode, work: workIntervalLength, shortRest: shortRestIntervalLength,
                          longRest: longRestIntervalLength, rounds: workIntervalsInSet,
                          stopAfterBreak: stopAfterBreak, countDuringSleep: countDuringSleep,
                          overrunLimit: max(0, -overrunTimeLimit))
    }

    init() {
        ledger = TBStudyLedger(defaults: .standard, calendar: .autoupdatingCurrent)
        session = TBSession(ledger: ledger)
        migrateMenuBarContentIfNeeded()
        KeyboardShortcuts.onKeyUp(for: .startStopTimer) { [weak self] in self?.startStop() }
        KeyboardShortcuts.onKeyUp(for: .pauseResumeTimer) { [weak self] in self?.perform(.pauseResume) }
        notifications.onPermissionChange = { [weak self] disabled in self?.notificationsDisabled = disabled }
        notifications.setActionHandler { [weak self] _, id in self?.perform(.skipRest(id)) }
        notifications.refreshPermission()

        let aem: NSAppleEventManager = NSAppleEventManager.shared()
        aem.setEventHandler(self,
                            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
                            forEventClass: AEEventClass(kInternetEventClass),
                            andEventID: AEEventID(kAEGetURL))

        refreshMenuBarTitle()
        scheduleDayChangeRefresh()
        NotificationCenter.default.addObserver(self, selector: #selector(onWillTerminate(_:)),
                                                name: NSApplication.willTerminateNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(onSleepBoundary(_:)),
                                                               name: name, object: nil)
        }
        for name in [Notification.Name.NSSystemTimeZoneDidChange, NSNotification.Name.NSSystemClockDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(onCalendarNotification(_:)), name: name, object: nil)
        }
    }

    @objc func handleGetURLEvent(_ event: NSAppleEventDescriptor,
                                 withReplyEvent: NSAppleEventDescriptor) {
        guard let urlString = event.forKeyword(AEKeyword(keyDirectObject))?.stringValue else {
            print("url handling error: cannot get url")
            return
        }
        let url = URL(string: urlString)
        guard url != nil,
              let scheme = url!.scheme,
              let host = url!.host else {
            print("url handling error: cannot parse url")
            return
        }
        guard scheme.caseInsensitiveCompare("tomatobar") == .orderedSame else {
            print("url handling error: unknown scheme \(scheme)")
            return
        }
        switch host.lowercased() {
        case "startstop":
            startStop()
        default:
            print("url handling error: unknown command \(host)")
            return
        }
    }

    func startStop() {
        perform(.startStop)
    }

    /// A confirmation belongs only to the phase the user saw when opening it.
    func setTimerMode(_ mode: TBTimerMode, confirmedID: UUID? = nil) {
        guard mode != timerMode, session.allowsModeChange(confirmedID: confirmedID) else { return }
        if session.state != .idle { startStop() }
        if session.completed > 0 { perform(.resetRounds) }
        timerMode = mode
        refreshMenuBarTitle()
    }

    func perform(_ action: TBSession.Action) {
        let previous = session.state
        let wasPaused = session.paused
        let previousID = session.id
        objectWillChange.send()
        let event = session.perform(action, at: .now(), settings: settings)
        if let event {
            logger.append(event: TBLogEventTransition(String(describing: event), from: previous, to: session.state))
            if previous == .rest {
                notifications.dismiss(previousID)
                if event == .timerFired {
                    notifications.send(
                        title: NSLocalizedString("TBTimer.onRestFinish.title", comment: "Break is over"),
                        body: session.state == .idle
                            ? NSLocalizedString("TBTimer.stopped", comment: "Ready for manual start")
                            : NSLocalizedString("TBTimer.onRestFinish.body", comment: "Back to work"),
                        category: .restFinished)
                }
            }
            if session.state == .rest {
                player.playDing()
                notifications.send(
                    title: NSLocalizedString("TBTimer.onRestStart.title", comment: "Time is up"),
                    body: session.longBreak
                        ? NSLocalizedString("TBTimer.onRestStart.long.body", comment: "Long break")
                        : NSLocalizedString("TBTimer.onRestStart.short.body", comment: "Short break"),
                    category: .restStarted, id: session.id)
            } else if session.studying && session.running {
                player.playWindup()
            }
        }
        if session.paused != wasPaused && (event == nil || session.paused) {
            logger.append(event: TBLogEventTransition(session.paused ? "pause" : "resume",
                                                     from: previous, to: session.state))
        }
        if event != nil || wasPaused != session.paused {
            syncPlayback()
        }
        refreshMenuBarTitle()
    }

    private func syncPlayback() {
        ticker?.cancel()
        ticker = nil
        player.stopTicking()
        switch session.state {
        case .idle: TBStatusItem.shared.setIcon(name: .idle)
        case .work, .countUp: TBStatusItem.shared.setIcon(name: .work)
        case .rest: TBStatusItem.shared.setIcon(name: session.longBreak ? .longRest : .shortRest)
        }
        if session.paused { TBStatusItem.shared.showPauseIcon() }
        guard session.running else { return }
        if session.studying { player.startTicking() }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(30))
        source.setEventHandler { [weak self] in self?.perform(.tick) }
        ticker = source
        source.resume()
    }

    func refreshMenuBarTitle() {
        switch menuBarContent {
        case .today:
            let format = NSLocalizedString(
                "TBStatusItem.todayTotal.format",
                comment: "Menu bar today's total, argument is the duration"
            )
            let duration = TBDurationFormat.string(from: todayStudySeconds)
            TBStatusItem.shared.setTitle(title: String(format: format, duration))
        case .hidden:
            TBStatusItem.shared.setTitle(title: nil)
        case .timer:
            if session.state != .idle {
                TBStatusItem.shared.setTitle(title: session.displayTime)
            } else {
                TBStatusItem.shared.setTitle(title: nil)
            }
        }
    }

    @objc private func onWillTerminate(_: Notification) {
        if session.running { session.perform(.pauseResume, at: .now(), settings: settings) }
        ledger.flush()
    }

    @objc private func onSleepBoundary(_ note: Notification) {
        if note.name == NSWorkspace.willSleepNotification {
            perform(.sleep)
        } else {
            perform(.wake)
            ledger.pruneExpired(relativeTo: Date())
            scheduleDayChangeRefresh()
        }
    }

    @objc private func onCalendarNotification(_: Notification) {
        DispatchQueue.main.async { [weak self] in self?.calendarChanged() }
    }

    private func calendarChanged() {
        perform(.tick)
        ledger.pruneExpired(relativeTo: Date())
        scheduleDayChangeRefresh()
    }

    private func scheduleDayChangeRefresh() {
        dayTimer?.invalidate()
        let calendar = Calendar.current
        guard let boundary = calendar.dateInterval(of: .day, for: Date())?.end else { return }
        let fireDate = boundary.addingTimeInterval(1)
        let dayTimer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            self?.calendarChanged()
        }
        self.dayTimer = dayTimer
        RunLoop.main.add(dayTimer, forMode: .common)
    }

    /// `showTimerInMenuBar` was the previous on/off switch. Keep that choice.
    private func migrateMenuBarContentIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "menuBarContent") == nil,
              defaults.object(forKey: "showTimerInMenuBar") != nil else {
            return
        }
        menuBarContent = defaults.bool(forKey: "showTimerInMenuBar") ? .timer : .hidden
    }
}
