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
