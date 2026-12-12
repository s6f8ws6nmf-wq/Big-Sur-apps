import Foundation

enum AppInfo {
    static let name = "WhatsApp Big Sur"
}

/// User preferences stored in UserDefaults (domain sk.bigsurapps.whatssur).
enum Settings {
    private static let d = UserDefaults.standard

    /// WhatsApp Web refuses old Safari versions by looking at the User-Agent, and its server
    /// answers "Sorry, something went wrong" when the User-Agent does not fit the browser
    /// that really sends the request. So the app keeps a short list of identities and, if
    /// WhatsApp shows its error page, automatically moves on to the next one (and remembers
    /// the one that worked).
    /// A fixed one can still be forced: defaults write sk.bigsurapps.whatssur UserAgent "..."
    static func safariUserAgent(_ version: String) -> String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
    }

    static func registerDefaults() {
        d.register(defaults: [
            "NotificationsEnabled": true,
            "NotificationPreview": true,
            "NotificationSound": true,
            "HideWhatsAppChatList": false,
            "PageZoom": 1.0,
            "UserAgentIndex": 0,
        ])
    }

    /// User-Agent set by hand with `defaults write`, if any.
    static var userAgentOverride: String? {
        let ua = (d.string(forKey: "UserAgent") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ua.isEmpty ? nil : ua
    }

    /// Identities tried in order. `nil` = WebKit's own, unmodified User-Agent.
    static var userAgentCandidates: [String?] {
        var list: [String?] = []
        if let o = userAgentOverride { list.append(o) }
        list.append(safariUserAgent("18.3"))
        list.append(safariUserAgent("17.6"))
        if let real = WebKitInfo.safariVersion { list.append(safariUserAgent(real)) }
        list.append(nil)
        var seen = Set<String>()
        return list.filter { seen.insert($0 ?? "<webkit>").inserted }
    }

    /// Index into `userAgentCandidates` of the identity that last worked.
    static var userAgentIndex: Int {
        get {
            let i = d.integer(forKey: "UserAgentIndex")
            return (0..<userAgentCandidates.count).contains(i) ? i : 0
        }
        set { d.set(newValue, forKey: "UserAgentIndex") }
    }

    static var userAgent: String? { userAgentCandidates[userAgentIndex] }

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

/// Which system WebKit (= Safari engine) the app is running on.
enum WebKitInfo {
    /// WebKit branch, e.g. 615 for Safari 16.4–16.6, 611 for Safari 14.1 (framework version "16615.3.12…").
    static let rawVersion: String = {
        let info = Bundle(identifier: "com.apple.WebKit")?.infoDictionary
        return (info?["CFBundleVersion"] as? String) ?? (info?["CFBundleShortVersionString"] as? String) ?? "?"
    }()

    static let branch: Int? = {
        guard let first = Int(rawVersion.split(separator: ".").first ?? "") else { return nil }
        return first % 1000
    }()

    /// Safari older than 16.4 (WebKit 615): current WhatsApp Web scripts no longer run there.
    static var isTooOld: Bool { (branch ?? 999) < 615 }

    /// Safari version matching the installed WebKit (only for the WebKit versions Big Sur can have).
    static var safariVersion: String? {
        switch branch {
        case 610: return "14.0"
        case 611: return "14.1"
        case 612: return "15.3"
        case 613: return "15.6"
        case 614: return "16.3"
        case 615: return "16.6"
        default: return nil
        }
    }

    /// Safari before 16.4 does not send the Sec-Fetch-* request headers that every
    /// current browser sends; WhatsApp's server may reject requests without them.
    static var lacksFetchMetadata: Bool { (branch ?? 999) < 615 }
}
