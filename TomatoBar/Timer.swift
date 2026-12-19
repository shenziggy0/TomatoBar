import KeyboardShortcuts
import SwiftState
import SwiftUI

class TBTimer: ObservableObject {
    @AppStorage("stopAfterBreak") var stopAfterBreak = false
    @AppStorage("workIntervalLength") var workIntervalLength = 25
    @AppStorage("shortRestIntervalLength") var shortRestIntervalLength = 5
    @AppStorage("longRestIntervalLength") var longRestIntervalLength = 15
    @AppStorage("workIntervalsInSet") var workIntervalsInSet = 4
    @AppStorage("timerMode") var timerMode: TBTimerMode = .pomodoro
    @AppStorage("menuBarContent") var menuBarContent: TBMenuBarContent = .timer
    @AppStorage("excludeCountUpSleep") var excludeCountUpSleep = false
    // This preference is "hidden"
    @AppStorage("overrunTimeLimit") var overrunTimeLimit = -60.0

    private var stateMachine = TBStateMachine(state: .idle)
    public let player = TBPlayer()
    private var consecutiveWorkIntervals: Int = 0
    private var notificationCenter = TBNotificationCenter()
    private var finishTime: Date?
    private var countUpSession = TBCountUpSession()
    private var studyAnchor: Date?
    private var studyCap: Date?
    private let studyLedger = TBStudyLedger(defaults: .standard, calendar: .autoupdatingCurrent)
    private var timerFormatter = DateComponentsFormatter()
    @Published var timeLeftString: String = ""
    @Published var todayStudySeconds: TimeInterval = 0
    @Published var timer: DispatchSourceTimer?
    @Published var sessionActive = false
    @Published var countUpPaused = false

    init() {
        /*
         * State diagram
         *
         *                 start/stop
         *       +--------------+-------------+
         *       |              |             |
         *       |  start/stop  |  timerFired |
         *       V    |         |    |        |
         * +--------+ |  +--------+  | +--------+
         * | idle   |--->| work   |--->| rest   |
         * +--------+    +--------+    +--------+
         *   A                  A        |    |
         *   |                  |        |    |
         *   |                  +--------+    |
         *   |  timerFired (!stopAfterBreak)  |
         *   |             skipRest           |
         *   |                                |
         *   +--------------------------------+
         *      timerFired (stopAfterBreak)
         *
         * Count-up mode uses the same start/stop event and never enters
         * work or rest: idle -> countUp -> idle. Pause and resume stay in
         * the countUp state so Pomodoro transitions are unchanged.
         */
        migrateMenuBarContentIfNeeded()

        stateMachine.addRoutes(event: .startStop, transitions: [.idle => .work]) { _ in
            self.timerMode == .pomodoro
        }
        stateMachine.addRoutes(event: .startStop, transitions: [.idle => .countUp]) { _ in
            self.timerMode == .countUp
        }
        stateMachine.addRoutes(event: .startStop, transitions: [
            .work => .idle, .rest => .idle, .countUp => .idle,
        ])
        stateMachine.addRoutes(event: .timerFired, transitions: [.work => .rest])
        stateMachine.addRoutes(event: .timerFired, transitions: [.rest => .idle]) { _ in
            self.stopAfterBreak
        }
        stateMachine.addRoutes(event: .timerFired, transitions: [.rest => .work]) { _ in
            !self.stopAfterBreak
        }
        stateMachine.addRoutes(event: .skipRest, transitions: [.rest => .work])

        /*
         * "Finish" handlers are called when time interval ended
         * "End"    handlers are called when time interval ended or was cancelled
         */
        stateMachine.addAnyHandler(.any => .work, handler: onWorkStart)
        stateMachine.addAnyHandler(.work => .rest, order: 0, handler: onWorkFinish)
        stateMachine.addAnyHandler(.work => .any, order: 1, handler: onWorkEnd)
        stateMachine.addAnyHandler(.any => .countUp, handler: onCountUpStart)
        stateMachine.addAnyHandler(.countUp => .any, order: 1, handler: onCountUpEnd)
        stateMachine.addAnyHandler(.any => .rest, handler: onRestStart)
        stateMachine.addAnyHandler(.rest => .work, handler: onRestFinish)
        stateMachine.addAnyHandler(.any => .idle, handler: onIdleStart)
        stateMachine.addAnyHandler(.any => .any, handler: { ctx in
            logger.append(event: TBLogEventTransition(fromContext: ctx))
        })

        stateMachine.addErrorHandler { ctx in fatalError("state machine context: <\(ctx)>") }

        timerFormatter.unitsStyle = .positional
        timerFormatter.allowedUnits = [.minute, .second]
        timerFormatter.zeroFormattingBehavior = .pad

        KeyboardShortcuts.onKeyUp(for: .startStopTimer, action: startStop)
        notificationCenter.setActionHandler(handler: onNotificationAction)

        let aem: NSAppleEventManager = NSAppleEventManager.shared()
        aem.setEventHandler(self,
                            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
                            forEventClass: AEEventClass(kInternetEventClass),
                            andEventID: AEEventID(kAEGetURL))

        reloadTodayTotal()
        refreshMenuBarTitle()
        scheduleDayChangeRefresh()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onWillTerminate(_:)),
            name: NSApplication.willTerminateNotification,
            object: nil
        )
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(onSleepBoundary(_:)),
                name: name,
                object: nil
            )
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
        stateMachine <-! .startStop
    }

    func skipRest() {
        stateMachine <-! .skipRest
    }

    func pauseCountUp() {
        guard timerMode == .countUp,
              stateMachine.state == .countUp,
              countUpSession.isRunning else {
            return
        }
        let now = Date()
        countUpSession.pause(at: now)
        accrueStudy(until: now)
        studyAnchor = nil
        studyLedger.flush()
        countUpPaused = true
        player.stopTicking()
        stopTimer()
        refreshTimeString()
        refreshMenuBarTitle()
    }

    func resumeCountUp() {
        guard timerMode == .countUp,
              stateMachine.state == .countUp,
              countUpSession.isPaused else {
            return
        }
        let now = Date()
        countUpSession.resume(at: now)
        beginStudy(at: now, cappedAt: nil)
        countUpPaused = false
        player.startTicking()
        startDispatchTimer()
        refreshTimeString()
        refreshMenuBarTitle()
    }

    /// Stops a running session first so its study time is recorded, then switches mode.
    func setTimerMode(_ mode: TBTimerMode) {
        guard mode != timerMode else {
            return
        }
        if stateMachine.state != .idle {
            startStop()
        }
        timerMode = mode
    }

    func updateTimeLeft() {
        refreshTimeString()
        if stateMachine.state == .work || countUpSession.isRunning {
            accrueStudy(until: Date())
        }
        refreshMenuBarTitle()
    }

    func reloadTodayTotal() {
        todayStudySeconds = studyLedger.seconds(on: Date())
    }

    /// Records any in-progress study, then zeros today's total. A session that
    /// is still running keeps counting from this moment.
    func clearTodayStudy() {
        flushStudy()
        studyLedger.clear(on: Date())
        reloadTodayTotal()
        refreshMenuBarTitle()
    }

    private func refreshTimeString() {
        if stateMachine.state == .countUp, countUpSession.isActive {
            timeLeftString = TBDurationFormat.string(from: countUpSession.elapsed(at: Date()))
        } else if let finishTime {
            timeLeftString = timerFormatter.string(from: Date(), to: finishTime) ?? "00:00"
        }
    }

    private func refreshMenuBarTitle() {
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
            if timer != nil || countUpPaused || countUpSession.frozenForSleep {
                TBStatusItem.shared.setTitle(title: timeLeftString)
            } else {
                TBStatusItem.shared.setTitle(title: nil)
            }
        }
    }

    private func startDispatchTimer() {
        timer?.cancel()
        let queue = DispatchQueue(label: "Timer")
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer = source
        source.schedule(deadline: .now(), repeating: .seconds(1), leeway: .never)
        source.setEventHandler(handler: onTimerTick)
        source.setCancelHandler(handler: onTimerCancel)
        source.resume()
    }

    private func startTimer(seconds: Int) {
        let start = Date()
        finishTime = start.addingTimeInterval(TimeInterval(seconds))
        countUpSession.stop()
        countUpPaused = false
        if stateMachine.state == .work {
            beginStudy(at: start, cappedAt: finishTime)
        }
        startDispatchTimer()
    }

    private func startCountUpTimer() {
        let start = Date()
        countUpSession.start(at: start)
        countUpPaused = false
        timeLeftString = TBDurationFormat.string(from: 0)
        beginStudy(at: start, cappedAt: nil)
        startDispatchTimer()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func onTimerTick() {
        /* Cannot publish updates from background thread */
        DispatchQueue.main.async { [self] in
            let state = stateMachine.state
            guard state == .work || state == .rest || state == .countUp else {
                return
            }
            if state == .countUp, !self.countUpSession.isRunning {
                return
            }
            updateTimeLeft()
            if state == .countUp {
                return
            }
            guard let finishTime else {
                return
            }
            let timeLeft = finishTime.timeIntervalSince(Date())
            if timeLeft <= 0 {
                /*
                 Ticks can be missed during the machine sleep.
                 Stop the timer if it goes beyond an overrun time limit.
                 */
                if timeLeft < overrunTimeLimit {
                    stateMachine <-! .startStop
                } else {
                    stateMachine <-! .timerFired
                }
            }
        }
    }

    private func onTimerCancel() {
        DispatchQueue.main.async { [self] in
            updateTimeLeft()
        }
    }

    private func onNotificationAction(action: TBNotification.Action) {
        if action == .skipRest, stateMachine.state == .rest {
            skipRest()
        }
    }

    private func onWorkStart(context _: TBStateMachine.Context) {
        sessionActive = true
        TBStatusItem.shared.setIcon(name: .work)
        player.playWindup()
        player.startTicking()
        startTimer(seconds: workIntervalLength * 60)
    }

    private func onWorkFinish(context _: TBStateMachine.Context) {
        consecutiveWorkIntervals += 1
        player.playDing()
    }

    private func onWorkEnd(context _: TBStateMachine.Context) {
        endStudy()
        player.stopTicking()
    }

    private func onCountUpStart(context _: TBStateMachine.Context) {
        sessionActive = true
        countUpPaused = false
        TBStatusItem.shared.setIcon(name: .work)
        player.playWindup()
        player.startTicking()
        startCountUpTimer()
    }

    private func onCountUpEnd(context _: TBStateMachine.Context) {
        endStudy()
        countUpSession.stop()
        countUpPaused = false
        player.stopTicking()
    }

    private func onRestStart(context _: TBStateMachine.Context) {
        var body = NSLocalizedString("TBTimer.onRestStart.short.body", comment: "Short break body")
        var length = shortRestIntervalLength
        var imgName = NSImage.Name.shortRest
        if consecutiveWorkIntervals >= workIntervalsInSet {
            body = NSLocalizedString("TBTimer.onRestStart.long.body", comment: "Long break body")
            length = longRestIntervalLength
            imgName = .longRest
            consecutiveWorkIntervals = 0
        }
        notificationCenter.send(
            title: NSLocalizedString("TBTimer.onRestStart.title", comment: "Time's up title"),
            body: body,
            category: .restStarted
        )
        TBStatusItem.shared.setIcon(name: imgName)
        sessionActive = true
        startTimer(seconds: length * 60)
    }

    private func onRestFinish(context ctx: TBStateMachine.Context) {
        if ctx.event == .skipRest {
            return
        }
        notificationCenter.send(
            title: NSLocalizedString("TBTimer.onRestFinish.title", comment: "Break is over title"),
            body: NSLocalizedString("TBTimer.onRestFinish.body", comment: "Break is over body"),
            category: .restFinished
        )
    }

    private func onIdleStart(context _: TBStateMachine.Context) {
        stopTimer()
        sessionActive = false
        countUpPaused = false
        countUpSession.stop()
        TBStatusItem.shared.setIcon(name: .idle)
        consecutiveWorkIntervals = 0
        refreshMenuBarTitle()
    }

    private func beginStudy(at start: Date, cappedAt cap: Date?) {
        studyAnchor = start
        studyCap = cap
    }

    private func accrueStudy(until now: Date) {
        guard let anchor = studyAnchor,
              let end = TBStudyClock.accrueEnd(anchor: anchor, now: now, cap: studyCap) else {
            return
        }
        studyLedger.add(from: anchor, to: end)
        studyAnchor = end
        reloadTodayTotal()
    }

    private func flushStudy() {
        accrueStudy(until: Date())
        studyLedger.flush()
    }

    private func endStudy() {
        flushStudy()
        studyAnchor = nil
        studyCap = nil
    }

    @objc private func onWillTerminate(_: Notification) {
        endStudy()
    }

    @objc private func onSleepBoundary(_ notification: Notification) {
        let now = Date()
        if notification.name == NSWorkspace.willSleepNotification {
            handleWillSleep(at: now)
        } else if notification.name == NSWorkspace.didWakeNotification {
            handleDidWake(at: now)
        }
        reloadTodayTotal()
        refreshMenuBarTitle()
    }

    /// Pomodoro keeps its study anchor so wake can fill the gap up to the
    /// scheduled work end. Count-up does the same unless sleep is excluded.
    private func handleWillSleep(at now: Date) {
        if stateMachine.state == .countUp,
           !TBStudyClock.shouldAccrueCountUpSleep(excludeSleep: excludeCountUpSleep),
           countUpSession.isRunning {
            countUpSession.willSleep(at: now, excludeSleep: true)
            accrueStudy(until: now)
            studyAnchor = nil
            studyLedger.flush()
            player.stopTicking()
            stopTimer()
            refreshTimeString()
            return
        }
        // 保留锚点，唤醒时补齐漏掉的计时。番茄钟仍只算到计划结束时间。
        flushStudy()
    }

    private func handleDidWake(at now: Date) {
        if stateMachine.state == .countUp, countUpSession.frozenForSleep {
            countUpSession.didWake(at: now, excludeSleep: true)
            beginStudy(at: now, cappedAt: nil)
            player.startTicking()
            startDispatchTimer()
            refreshTimeString()
            return
        }
        flushStudy()
        refreshTimeString()
    }

    private func handleDayChange() {
        flushStudy()
        studyLedger.pruneExpired(relativeTo: Date())
        reloadTodayTotal()
        refreshMenuBarTitle()
        scheduleDayChangeRefresh()
    }

    private func scheduleDayChangeRefresh() {
        let calendar = Calendar.current
        guard let nextMidnight = calendar.nextDate(
            after: Date(),
            matching: DateComponents(hour: 0, minute: 0, second: 0),
            matchingPolicy: .nextTime
        ) else {
            return
        }
        let fireDate = nextMidnight.addingTimeInterval(1)
        let dayTimer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            self?.handleDayChange()
        }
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
