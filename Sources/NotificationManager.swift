import Cocoa
import UserNotifications

/// macOS notifications for new WhatsApp messages and finished downloads.
/// Uses UNUserNotificationCenter (macOS 10.14+); if the system refuses it for this
/// self-signed app, falls back to the older NSUserNotificationCenter which still works on Big Sur.
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, NSUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    var onMessageClicked: ((_ jsId: String, _ chat: String) -> Void)?

    private var useLegacy = false
    private var lastPageNotification: [String: Date] = [:]
    private var lastFallback: [String: Int] = [:]
    private var tagToIdentifier: [String: String] = [:]

    func setup() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        NSUserNotificationCenter.default.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, error in
            DispatchQueue.main.async {
                if let error = error {
                    NSLog("WhatsApp Big Sur: UNUserNotificationCenter unavailable (%@), using legacy notifications", error.localizedDescription)
                    self?.useLegacy = true
                } else if !granted {
                    NSLog("WhatsApp Big Sur: notifications not allowed – enable them in System Preferences → Notifications → WhatsApp Big Sur")
                }
            }
        }
    }

    // MARK: - From the page (window.Notification polyfill)

    func handlePage(_ body: [String: Any]) {
        let action = body["action"] as? String ?? ""
        switch action {
        case "show":
            let jsId = body["id"] as? String ?? UUID().uuidString
            let title = body["title"] as? String ?? "WhatsApp"
            let text = body["body"] as? String ?? ""
            let tag = body["tag"] as? String ?? ""
            let silent = (body["silent"] as? NSNumber)?.boolValue ?? false
            let icon = body["icon"] as? String ?? ""
            message(jsId: jsId, chat: title, body: text, tag: tag, silent: silent, iconDataURL: icon)
        case "close":
            let id = (body["tag"] as? String).flatMap { tagToIdentifier[$0] } ?? "msg-" + (body["id"] as? String ?? "")
            remove(identifier: id)
        case "info":
            simple(title: body["title"] as? String ?? AppInfo.name, body: body["body"] as? String ?? "")
        default:
            break
        }
    }

    private func message(jsId: String, chat: String, body: String, tag: String, silent: Bool, iconDataURL: String) {
        lastPageNotification[chat] = Date()
        guard Settings.notificationsEnabled else { return }
        let identifier = "msg-" + jsId
        if !tag.isEmpty { tagToIdentifier[tag] = identifier }
        post(identifier: identifier,
             title: chat,
             body: Settings.notificationPreview ? body : "Nová správa",
             sound: Settings.notificationSound && !silent,
             info: ["kind": "msg", "jsId": jsId, "chat": chat],
             thread: chat,
             image: Self.imageData(fromDataURL: iconDataURL))
    }

    /// Backup path: unread counter of a chat grew but the page did not notify.
    func fallbackMessage(chat: String, preview: String, unread: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, Settings.notificationsEnabled else { return }
            if let last = self.lastPageNotification[chat], Date().timeIntervalSince(last) < 20 { return }
            if self.lastFallback[chat] == unread { return }
            self.lastFallback[chat] = unread
            let body = Settings.notificationPreview && !preview.isEmpty ? preview
                : (unread == 1 ? "1 nová správa" : "\(unread) nových správ")
            self.post(identifier: "fb-" + UUID().uuidString, title: chat, body: body,
                      sound: Settings.notificationSound, info: ["kind": "msg", "jsId": "", "chat": chat],
                      thread: chat, image: nil)
        }
    }

    func fileDownloaded(_ url: URL) {
        post(identifier: "file-" + UUID().uuidString, title: "Súbor stiahnutý",
             body: url.lastPathComponent + " – kliknutím ukážem vo Finderi",
             sound: false, info: ["kind": "file", "path": url.path], thread: "downloads", image: nil)
    }

    func simple(title: String, body: String) {
        post(identifier: "info-" + UUID().uuidString, title: title, body: body, sound: false,
             info: ["kind": "info"], thread: "info", image: nil)
    }

    func test() {
        let was = Settings.notificationsEnabled
        if !was { simple(title: "Notifikácie sú vypnuté", body: "Zapni ich v menu \(AppInfo.name) → Notifikácie."); return }
        post(identifier: "test-" + UUID().uuidString, title: AppInfo.name, body: "Takto bude vyzerať upozornenie na novú správu 👋",
             sound: Settings.notificationSound, info: ["kind": "info"], thread: "info", image: nil)
    }

    // MARK: - Posting

    private func post(identifier: String, title: String, body: String, sound: Bool,
                      info: [String: String], thread: String, image: Data?) {
        if useLegacy {
            let n = NSUserNotification()
            n.identifier = identifier
            n.title = title
            n.informativeText = body
            n.userInfo = info
            if sound { n.soundName = NSUserNotificationDefaultSoundName }
            if let image = image { n.contentImage = NSImage(data: image) }
            NSUserNotificationCenter.default.deliver(n)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = info
        content.threadIdentifier = thread
        if sound { content.sound = .default }
        if let image = image {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            if (try? image.write(to: file)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "icon", url: file, options: nil) {
                content.attachments = [attachment]
            }
        }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            if let error = error {
                NSLog("WhatsApp Big Sur: notification failed (%@), switching to legacy", error.localizedDescription)
                DispatchQueue.main.async {
                    guard let self = self, !self.useLegacy else { return }
                    self.useLegacy = true
                    self.post(identifier: identifier, title: title, body: body, sound: sound, info: info, thread: thread, image: image)
                }
            }
        }
    }

    private func remove(identifier: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
        for n in NSUserNotificationCenter.default.deliveredNotifications where n.identifier == identifier {
            NSUserNotificationCenter.default.removeDeliveredNotification(n)
        }
    }

    private static func imageData(fromDataURL s: String) -> Data? {
        guard s.hasPrefix("data:"), let comma = s.firstIndex(of: ",") else { return nil }
        let header = s[..<comma]
        guard header.contains(";base64") else { return nil }
        return Data(base64Encoded: String(s[s.index(after: comma)...]))
    }

    // MARK: - Clicks

    private func handleClick(_ info: [AnyHashable: Any]) {
        let kind = info["kind"] as? String ?? ""
        if kind == "file", let path = info["path"] as? String {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        if kind == "msg" {
            onMessageClicked?(info["jsId"] as? String ?? "", info["chat"] as? String ?? "")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        DispatchQueue.main.async { self.handleClick(info) }
        completionHandler()
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, shouldPresent notification: NSUserNotification) -> Bool {
        true
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, didActivate notification: NSUserNotification) {
        handleClick(notification.userInfo ?? [:])
    }
}
