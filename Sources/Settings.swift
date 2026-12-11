import Foundation

/// User preferences stored in UserDefaults (domain sk.bigsurapps.whatssur).
enum Settings {
    private static let d = UserDefaults.standard

    /// WhatsApp Web refuses old Safari versions only by looking at the User-Agent.
    /// The page itself runs in the system WebKit (= the Safari engine on Big Sur),
    /// we just announce a newer Safari so the "unsupported browser" screen is skipped.
    /// Can be overridden: defaults write sk.bigsurapps.whatssur UserAgent "..."
    static let defaultUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    static func registerDefaults() {
        d.register(defaults: [
            "NotificationsEnabled": true,
            "NotificationPreview": true,
            "NotificationSound": true,
            "HideWhatsAppChatList": false,
            "PageZoom": 1.0,
            "UserAgent": defaultUserAgent,
        ])
    }

    static var userAgent: String {
        let ua = d.string(forKey: "UserAgent") ?? ""
        return ua.isEmpty ? defaultUserAgent : ua
    }

    static var notificationsEnabled: Bool {
        get { d.bool(forKey: "NotificationsEnabled") }
        set { d.set(newValue, forKey: "NotificationsEnabled") }
    }

    static var notificationPreview: Bool {
        get { d.bool(forKey: "NotificationPreview") }
        set { d.set(newValue, forKey: "NotificationPreview") }
    }

    static var notificationSound: Bool {
        get { d.bool(forKey: "NotificationSound") }
        set { d.set(newValue, forKey: "NotificationSound") }
    }

    static var hideWhatsAppChatList: Bool {
        get { d.bool(forKey: "HideWhatsAppChatList") }
        set { d.set(newValue, forKey: "HideWhatsAppChatList") }
    }

    static var pageZoom: Double {
        get {
            let z = d.double(forKey: "PageZoom")
            return z <= 0 ? 1.0 : z
        }
        set { d.set(newValue, forKey: "PageZoom") }
    }

    static var downloadFolder: URL {
        get {
            if let path = d.string(forKey: "DownloadFolder"), !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            if let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                return dl
            }
            return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        }
        set { d.set(newValue.path, forKey: "DownloadFolder") }
    }
}
