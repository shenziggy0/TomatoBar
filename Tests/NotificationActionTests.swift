import Foundation

@main
struct NotificationActionTests {
    static func main() {
        var events: [String] = []
        let action: TBNotificationHandler = { events.append($0.rawValue) }
        let completion = { events.append("完成") }
        TBNotification.respond(to: "skipRest", handler: action, completion: completion)
        precondition(events == ["skipRest", "完成"])
        TBNotification.respond(to: "unknown", handler: action, completion: completion)
        TBNotification.respond(to: "skipRest", handler: nil, completion: completion)
        precondition(events == ["skipRest", "完成", "完成", "完成"])
        print("Notification action tests passed")
    }
}
