import UserNotifications

enum TBNotification {
    enum Category: String {
        case restStarted, restFinished
    }

    enum Action: String {
        case skipRest
    }

    static func respond(to identifier: String, requestID: String, handler: TBNotificationHandler?, completion: () -> Void) {
        defer { completion() }
        guard let action = Action(rawValue: identifier), let id = UUID(uuidString: requestID) else { return }
        handler?(action, id)
    }
}

typealias TBNotificationHandler = (TBNotification.Action, UUID) -> Void

class TBNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    private var center = UNUserNotificationCenter.current()
    private var handler: TBNotificationHandler?

    var onPermissionChange: ((Bool) -> Void)?

    func refreshPermission() {
        center.getNotificationSettings { [weak self] settings in
            let denied = settings.authorizationStatus == .denied || settings.alertSetting == .disabled
            DispatchQueue.main.async { self?.onPermissionChange?(denied) }
        }
    }

    override init() {
        super.init()

        center.requestAuthorization(
            options: [.alert]
        ) { [weak self] _, error in
            self?.refreshPermission()
            if error != nil {
                print("Error requesting notification authorization: \(error!)")
            }
        }

        center.delegate = self

        let actionSkipRest = UNNotificationAction(
            identifier: TBNotification.Action.skipRest.rawValue,
            title: NSLocalizedString("TBTimer.onRestStart.skip.title", comment: "Skip"),
            options: []
        )
        let restStartedCategory = UNNotificationCategory(
            identifier: TBNotification.Category.restStarted.rawValue,
            actions: [actionSkipRest],
            intentIdentifiers: []
        )
        let restFinishedCategory = UNNotificationCategory(
            identifier: TBNotification.Category.restFinished.rawValue,
            actions: [],
            intentIdentifiers: []
        )

        center.setNotificationCategories([
            restStartedCategory,
            restFinishedCategory,
        ])
    }

    func setActionHandler(handler: @escaping TBNotificationHandler) {
        self.handler = handler
    }

    func userNotificationCenter(_: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func dismiss(_ id: UUID) {
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    func userNotificationCenter(_: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void)
    {
        let identifier = response.actionIdentifier
        let requestID = response.notification.request.identifier
        DispatchQueue.main.async { [weak self] in
            TBNotification.respond(to: identifier, requestID: requestID, handler: self?.handler, completion: completionHandler)
        }
    }

    func send(title: String, body: String, category: TBNotification.Category, id: UUID = UUID()) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category.rawValue
        let request = UNNotificationRequest(
            identifier: id.uuidString,
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if error != nil {
                print("Error adding notification: \(error!)")
            }
        }
    }
}
