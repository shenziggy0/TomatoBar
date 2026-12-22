import KeyboardShortcuts
import LaunchAtLogin
import SwiftUI

extension KeyboardShortcuts.Name {
    static let pauseResumeTimer = Self("pauseResumeTimer")
    static let startStopTimer = Self("startStopTimer")
}

private struct IntervalsView: View {
    @EnvironmentObject var timer: TBTimer
    private var minStr = NSLocalizedString("IntervalsView.min", comment: "min")

    var body: some View {
        VStack {
            Stepper(value: $timer.workIntervalLength, in: 1 ... 60) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.workIntervalLength.label",
                                           comment: "Work interval label"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String.localizedStringWithFormat(minStr, timer.workIntervalLength))
                }
            }
            Stepper(value: $timer.shortRestIntervalLength, in: 1 ... 60) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.shortRestIntervalLength.label",
                                           comment: "Short rest interval label"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String.localizedStringWithFormat(minStr, timer.shortRestIntervalLength))
                }
            }
            Stepper(value: $timer.longRestIntervalLength, in: 1 ... 60) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.longRestIntervalLength.label",
                                           comment: "Long rest interval label"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String.localizedStringWithFormat(minStr, timer.longRestIntervalLength))
                }
            }
            .help(NSLocalizedString("IntervalsView.longRestIntervalLength.help",
                                    comment: "Long rest interval hint"))
            Stepper(value: $timer.workIntervalsInSet, in: 1 ... 10) {
                HStack {
                    Text(NSLocalizedString("IntervalsView.workIntervalsInSet.label",
                                           comment: "Work intervals in a set label"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(timer.workIntervalsInSet)")
                }
            }
            .disabled(timer.session.completed > 0)
            .help(NSLocalizedString("IntervalsView.workIntervalsInSet.help",
                                    comment: "Work intervals in set hint"))
            Spacer().frame(minHeight: 0)
        }
        .padding(4)
    }
}

private struct SettingsView: View {
    @EnvironmentObject var timer: TBTimer
    @ObservedObject private var launchAtLogin = LaunchAtLogin.observable

    var body: some View {
        VStack {
            KeyboardShortcuts.Recorder(for: .startStopTimer) {
                Text(NSLocalizedString("SettingsView.shortcut.label",
                                       comment: "Shortcut label"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            KeyboardShortcuts.Recorder(for: .pauseResumeTimer) {
                Text("Settings.pause").frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle(isOn: $timer.countDuringSleep) {
                Text("Settings.sleep").frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch)
            if timer.timerMode == .pomodoro {
                Toggle(isOn: $timer.stopAfterBreak) {
                    Text("SettingsView.stopAfterBreak.label")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch)
            }
            HStack {
                Text(NSLocalizedString("SettingsView.menuBarContent.label",
                                       comment: "Menu bar content label"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Picker("SettingsView.menuBarContent.label", selection: Binding(
                    get: { timer.menuBarContent },
                    set: { newValue in
                        timer.menuBarContent = newValue
                        timer.refreshMenuBarTitle()
                    }
                )) {
                    Text(NSLocalizedString("SettingsView.menuBarContent.timer",
                                           comment: "Menu bar shows the current timer"))
                        .tag(TBMenuBarContent.timer)
                    Text(NSLocalizedString("SettingsView.menuBarContent.today",
                                           comment: "Menu bar shows today's study total"))
                        .tag(TBMenuBarContent.today)
                    Text(NSLocalizedString("SettingsView.menuBarContent.hidden",
                                           comment: "Menu bar shows no text"))
                        .tag(TBMenuBarContent.hidden)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            Toggle(isOn: $launchAtLogin.isEnabled) {
                Text(NSLocalizedString("SettingsView.launchAtLogin.label",
                                       comment: "Launch at login label"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch)
            if timer.notificationsDisabled {
                Button("Settings.notifications") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
            }
            Spacer().frame(minHeight: 0)
        }
        .padding(4)
        .onAppear { timer.notifications.refreshPermission() }
    }
}

private struct SoundsView: View {
    @EnvironmentObject var player: TBPlayer

    private func volume(_ sound: TBPlayer.Sound) -> Binding<Double> {
        switch sound {
        case .windup: return $player.windupVolume
        case .ding: return $player.dingVolume
        case .ticking: return $player.tickingVolume
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(TBPlayer.Sound.allCases) { sound in
                HStack {
                    Text(sound.label).frame(width: 80, alignment: .leading)
                    if player.available(sound) {
                        Slider(value: volume(sound), in: 0...1) { Text(sound.label) }
                            .labelsHidden()
                            .simultaneousGesture(TapGesture(count: 2).onEnded { volume(sound).wrappedValue = 1 })
                        Button { player.audition(sound) } label: { Image(systemName: "play.fill") }
                            .help(Text("Sound.preview"))
                            .accessibilityLabel(Text("Sound.preview") + Text(" ") + Text(sound.label))
                            .disabled(player.muted)
                    } else {
                        Text("Sound.unavailable").foregroundColor(.secondary)
                        Spacer()
                    }
                }
            }
            Toggle(isOn: $player.muted) {
                Text("Sound.mute").frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch)
        }
        .padding(4)
    }
}

private struct StatisticsView: View {
    @ObservedObject var timer: TBTimer
    @State private var confirmingClear = false
    @State private var dayToClear = ""

    var body: some View {
        let days = timer.week
        let peak = max(1, days.map(\.seconds).max() ?? 0)
        let total = days.reduce(0) { $0 + $1.seconds }
        VStack(spacing: 10) {
            HStack {
                Text("Stats.sevenDays")
                Spacer()
                Text(TBDurationFormat.string(from: total)).font(.headline.monospacedDigit())
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(days) { day in
                    let duration = TBDurationFormat.string(from: day.seconds)
                    VStack(spacing: 4) {
                        Text("\(TBDurationFormat.wholeSeconds(day.seconds) / 60)").font(.caption.monospacedDigit())
                        RoundedRectangle(cornerRadius: 3)
                            .fill(day.id == days.last?.id ? Color.accentColor : Color.secondary.opacity(0.55))
                            .frame(width: 18, height: max(2, CGFloat(day.seconds / peak) * 58))
                        Text(day.date, formatter: Self.dayFormat).font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .help(duration)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(day.date, style: .date))
                    .accessibilityValue(Text(duration))
                }
            }
            Divider()
            Stepper(value: $timer.dailyGoalMinutes, in: 0...1440, step: 15) {
                HStack {
                    Text("Stats.goal")
                    Spacer()
                    if timer.dailyGoalMinutes > 0 {
                        Text(String.localizedStringWithFormat(NSLocalizedString("IntervalsView.min", comment: "Minutes"),
                                                              timer.dailyGoalMinutes))
                    } else {
                        Text("Stats.off").foregroundColor(.secondary)
                    }
                }
            }
            Button("TBPopoverView.clearToday.label") {
                dayToClear = timer.todayKey
                confirmingClear = true
            }
            .controlSize(.small)
            .disabled(timer.todayStudySeconds <= 0)
            .alert(isPresented: $confirmingClear) {
                Alert(title: Text("TBPopoverView.clearToday.label"),
                      message: Text("TBPopoverView.clearToday.help"),
                      primaryButton: .destructive(Text("TBPopoverView.clearToday.confirm")) {
                          timer.perform(.clearToday(dayToClear))
                      }, secondaryButton: .cancel(Text("TBPopoverView.clearToday.cancel")))
            }
        }
        .padding(4)
    }

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("Md")
        return formatter
    }()
}

private enum ChildView {
    case intervals, stats, settings, sounds
}

private struct PopoverSize: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

struct TBPopoverView: View {
    @ObservedObject var timer: TBTimer
    @State private var tab = ChildView.stats
    private struct ModeChange: Identifiable {
        let id: UUID
        let mode: TBTimerMode
    }
    @State private var pendingChange: ModeChange?

    private var session: TBSession { timer.session }
    private var pomodoro: Bool { timer.timerMode == .pomodoro }

    private var modeBinding: Binding<TBTimerMode> {
        Binding(get: { timer.timerMode }, set: { mode in
            guard mode != timer.timerMode else { return }
            if !session.needsModeConfirmation {
                timer.setTimerMode(mode)
            } else {
                pendingChange = ModeChange(id: session.id, mode: mode)
            }
        })
    }

    private var phase: LocalizedStringKey {
        switch session.state {
        case .idle: return "Phase.ready"
        case .work: return "Phase.work"
        case .countUp: return "TBPopoverView.mode.countUp"
        case .rest: return session.longBreak ? "Phase.long" : "Phase.short"
        }
    }

    private var clock: some View {
        VStack(spacing: 4) {
            HStack {
                Text(phase).foregroundColor(session.state == .rest ? .green : .primary)
                if session.paused { Label("Phase.paused", systemImage: "pause.circle") }
                if pomodoro {
                    Spacer()
                    Text("Phase.completed")
                    Text("\(session.completed)/\(timer.workIntervalsInSet)")
                        .font(.body.monospacedDigit())
                    if session.state == .idle && session.completed > 0 {
                        Button { timer.perform(.resetRounds) } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(.plain)
                        .help(Text("Phase.reset"))
                        .accessibilityLabel(Text("Phase.reset"))
                    }
                }
            }
            Text(session.state == .idle
                 ? TBDurationFormat.string(from: pomodoro ? Double(timer.workIntervalLength) * 60 : 0)
                 : session.displayTime)
                .font(.system(size: 40, weight: .medium, design: .rounded).monospacedDigit())
            HStack {
                if session.state == .idle {
                    Button {
                        timer.startStop()
                        TBStatusItem.shared.closePopover(nil)
                    } label: {
                        Text("TBPopoverView.start.label").frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button { timer.perform(.pauseResume) } label: {
                        Text(LocalizedStringKey(session.paused ? "Action.resume" : "Action.pause"))
                            .frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(.defaultAction)
                    if session.state == .rest {
                        Button("TBTimer.onRestStart.skip.title") { timer.perform(.skipRest(session.id)) }
                    }
                    Button("TBPopoverView.stop.label") { timer.startStop() }
                }
            }
            .controlSize(.large)
        }
    }

    private var today: some View {
        let total = timer.todayStudySeconds
        let goal = Double(timer.dailyGoalMinutes) * 60
        return VStack(spacing: 4) {
            HStack {
                Text("TBPopoverView.todayTotal.label")
                Spacer()
                Text(TBDurationFormat.string(from: total)).font(.body.monospacedDigit())
                if goal > 0 {
                    Text(verbatim: "\(TBDurationFormat.goalPercent(total, goalMinutes: timer.dailyGoalMinutes))%").foregroundColor(.secondary)
                }
            }
            if goal > 0 { ProgressView(value: min(1, total / goal)) }
        }
        .help(Text("TBPopoverView.todayTotal.help"))
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Mode.label", selection: modeBinding) {
                Text("TBPopoverView.mode.pomodoro").tag(TBTimerMode.pomodoro)
                Text("TBPopoverView.mode.countUp").tag(TBTimerMode.countUp)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .help(Text("TBPopoverView.mode.help"))
            .onChange(of: timer.timerMode) { mode in
                if mode == .countUp && tab == .intervals { tab = .stats }
            }
            clock
            today
            Picker("Tab.label", selection: $tab) {
                if pomodoro { Text("TBPopoverView.intervals.label").tag(ChildView.intervals) }
                Text("Tab.stats").tag(ChildView.stats)
                Text("TBPopoverView.settings.label").tag(ChildView.settings)
                Text("TBPopoverView.sounds.label").tag(ChildView.sounds)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            GroupBox {
                switch tab {
                case .intervals: IntervalsView().environmentObject(timer)
                case .stats: StatisticsView(timer: timer)
                case .settings: SettingsView().environmentObject(timer)
                case .sounds: SoundsView().environmentObject(timer.player)
                }
            }
            HStack {
                Button("TBPopoverView.about.label") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel()
                }.keyboardShortcut("a")
                Spacer()
                Button("TBPopoverView.quit.label") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
        }
        .frame(minWidth: 324, idealWidth: 324)
        .fixedSize()
        .padding(14)
        .background(GeometryReader { Color.clear.preference(key: PopoverSize.self, value: $0.size) })
        .onPreferenceChange(PopoverSize.self) { size in
            DispatchQueue.main.async { TBStatusItem.shared.resize(to: size) }
        }
        .alert(item: $pendingChange) { change in
            Alert(title: Text("Mode.confirm"), message: Text("Mode.message"),
                  primaryButton: .destructive(Text("Mode.switch")) {
                      timer.setTimerMode(change.mode, confirmedID: change.id)
                  }, secondaryButton: .cancel())
        }
    }
}
