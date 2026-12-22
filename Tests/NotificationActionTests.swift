import Foundation

@main
struct NotificationActionTests {
    static func main() {
        var events: [String] = []
        let id = UUID()
        let action: TBNotificationHandler = { action, target in
            precondition(target == id)
            events.append(action.rawValue)
        }
        let completion = { events.append("完成") }
        TBNotification.respond(to: "skipRest", requestID: id.uuidString, handler: action, completion: completion)
        precondition(events == ["skipRest", "完成"])
        TBNotification.respond(to: "unknown", requestID: id.uuidString, handler: action, completion: completion)
        TBNotification.respond(to: "skipRest", requestID: id.uuidString, handler: nil, completion: completion)
        precondition(events == ["skipRest", "完成", "完成", "完成"])
        TBNotification.respond(to: "skipRest", requestID: "invalid", handler: action, completion: completion)
        precondition(events == ["skipRest", "完成", "完成", "完成", "完成"])
        print("Notification action tests passed")
    }
}
