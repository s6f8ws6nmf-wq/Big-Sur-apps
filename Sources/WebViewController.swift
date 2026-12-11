import Cocoa
import WebKit

/// Forwards script messages without retaining the controller (avoids a retain cycle).
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}

final class WebViewController: NSViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let home = URL(string: "https://web.whatsapp.com/")!

    private(set) var webView: WKWebView!
    var onChats: ((Bool, [ChatItem]) -> Void)?
    var onTitle: ((String) -> Void)?
    private var titleObservation: NSKeyValueObservation?
    private var retryTimer: Timer?

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // persistent → stays logged in
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.setValue(true, forKey: "developerExtrasEnabled") // right click → Inspect Element
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = false

        let ucc = WKUserContentController()
        for name in ["polyfills", "bridge"] {
            if let src = Self.loadScript(name) {
                ucc.addUserScript(WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            } else {
                NSLog("WhatsSur: missing %@.js in app bundle", name)
            }
        }
        let proxy = WeakScriptHandler(self)
        for name in ["wsChats", "wsNotify", "wsDownload", "wsLog"] {
            ucc.add(proxy, name: name)
        }
        config.userContentController = ucc

        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.customUserAgent = Settings.userAgent
        web.allowsBackForwardNavigationGestures = false
        web.allowsMagnification = false
        web.pageZoom = CGFloat(Settings.pageZoom)
        Self.disableOcclusionThrottling(web)
        webView = web

        // Container so the page starts below the unified toolbar (safe area).
        let container = NSView(frame: web.frame)
        web.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            web.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container

        titleObservation = web.observe(\.title, options: [.new]) { [weak self] wv, _ in
            self?.onTitle?(wv.title ?? "")
        }
        web.load(URLRequest(url: Self.home))
    }

    private static func loadScript(_ name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// WebKit throttles pages in hidden/occluded windows. Turn that off when the
    /// (long-standing) WKWebView switch exists, so messages keep arriving in background.
    private static func disableOcclusionThrottling(_ web: WKWebView) {
        let sel = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard web.responds(to: sel), let imp = web.method(for: sel) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(imp, to: Setter.self)(web, sel, false)
    }

    // MARK: - Public API used by the window / menus

    func reload() {
        if webView.url?.host?.hasSuffix("whatsapp.com") == true {
            webView.reload()
        } else {
            webView.load(URLRequest(url: Self.home))
        }
    }

    func zoom(by delta: Double) {
        var z = delta == 0 ? 1.0 : Settings.pageZoom + delta
        z = min(2.0, max(0.6, (z * 10).rounded() / 10))
        Settings.pageZoom = z
        webView.pageZoom = CGFloat(z)
    }

    func applySettings() {
        js("window.__wsur && window.__wsur.setHideSide(\(Settings.hideWhatsAppChatList ? "true" : "false"))")
    }

    func openChat(name: String, focus: Bool) {
        js("window.__wsur && window.__wsur.openChat(\(Self.jsString(name)))")
        if focus { view.window?.makeFirstResponder(webView) }
    }

    func searchChats(_ text: String) {
        js("window.__wsur && window.__wsur.searchChats(\(Self.jsString(text)))")
    }

    func newChat() {
        js("window.__wsur && window.__wsur.newChat()")
        view.window?.makeFirstResponder(webView)
    }

    func notificationClicked(id: String, chat: String) {
        view.window?.makeFirstResponder(webView)
        js("window.__wsur && window.__wsur.notificationClicked(\(Self.jsString(id)), \(Self.jsString(chat)))")
    }

    /// "Poslať súbory…" – choose files natively, hand them to the open chat (like drag & drop).
    func pickAndAttachFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Vyber súbory, ktoré chceš poslať do otvoreného chatu"
        panel.prompt = "Poslať"
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            self?.attach(urls: panel.urls)
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: handler) }
        else { panel.begin(completionHandler: handler) }
    }

    private func attach(urls: [URL]) {
        let limit = 200 * 1024 * 1024
        var queue = urls
        func next() {
            guard !queue.isEmpty else {
                js("window.__wsur && window.__wsur.dropPendingFiles()")
                return
            }
            let url = queue.removeFirst()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= limit else {
                    DispatchQueue.main.async {
                        NotificationManager.shared.simple(title: "Súbor sa nedá poslať",
                                                          body: "\(url.lastPathComponent) je príliš veľký alebo nečitateľný.")
                        next()
                    }
                    return
                }
                let id = UUID().uuidString
                let type = Self.mimeType(for: url)
                let chunk = 3 * 1024 * 1024
                var parts: [String] = []
                var offset = 0
                while offset < data.count {
                    let end = min(offset + chunk, data.count)
                    parts.append(data.subdata(in: offset..<end).base64EncodedString())
                    offset = end
                }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.js("window.__wsur && window.__wsur.fileBegin(\(Self.jsString(id)), \(Self.jsString(url.lastPathComponent)), \(Self.jsString(type)))")
                    for p in parts { self.js("window.__wsur && window.__wsur.fileChunk(\(Self.jsString(id)), '\(p)')") }
                    self.js("window.__wsur && window.__wsur.fileEnd(\(Self.jsString(id)))")
                    next()
                }
            }
        }
        next()
    }

    private static func mimeType(for url: URL) -> String {
        if let type = try? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier,
           let mime = UTTypeCopyPreferredTagWithClass(type as CFString, kUTTagClassMIMEType)?.takeRetainedValue() {
            return mime as String
        }
        return "application/octet-stream"
    }

    private func js(_ source: String) {
        webView.evaluateJavaScript(source) { _, error in
            if let error = error { NSLog("WhatsSur JS error: %@", error.localizedDescription) }
        }
    }

    static func jsString(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]),
              let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        // json is ["..."] – strip the array brackets; escape line separators for JS.
        return String(json.dropFirst().dropLast())
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    // MARK: - Messages from the page

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "wsChats":
            guard let body = message.body as? [String: Any] else { return }
            let loggedIn = (body["loggedIn"] as? NSNumber)?.boolValue ?? false
            let list = (body["chats"] as? [[String: Any]] ?? []).compactMap { ChatItem($0) }
            onChats?(loggedIn, list)
        case "wsNotify":
            guard let body = message.body as? [String: Any] else { return }
            NotificationManager.shared.handlePage(body)
        case "wsDownload":
            guard let body = message.body as? [String: Any] else { return }
            DownloadManager.shared.handlePage(body)
        case "wsLog":
            NSLog("WhatsSur page: %@", String(describing: message.body))
        default:
            break
        }
    }

    // MARK: - Navigation

    private static func isWhatsApp(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "whatsapp.com" || host.hasSuffix(".whatsapp.com")
            || host.hasSuffix(".whatsapp.net") || host == "wa.me"
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let scheme = url.scheme?.lowercased() ?? ""
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true

        if #available(macOS 11.3, *), navigationAction.shouldPerformDownload {
            if scheme == "blob" || scheme == "data" {
                js("window.__wsur && window.__wsur.saveURL(\(Self.jsString(url.absoluteString)), '')")
                decisionHandler(.cancel)
            } else {
                decisionHandler(.download)
            }
            return
        }
        if scheme == "blob" || scheme == "data" {
            if mainFrame {
                // Never replace WhatsApp with a file preview: save it instead.
                js("window.__wsur && window.__wsur.saveURL(\(Self.jsString(url.absoluteString)), '')")
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
            return
        }
        if scheme == "about" || Self.isWhatsApp(url) || !mainFrame {
            decisionHandler(.allow)
            return
        }
        // External links open in Safari.
        if scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        var attachment = false
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition") {
            attachment = disposition.lowercased().contains("attachment")
        }
        if attachment || !navigationResponse.canShowMIMEType {
            if #available(macOS 11.3, *) {
                decisionHandler(.download)
                return
            }
            if let url = navigationResponse.response.url {
                DownloadManager.shared.download(url: url, suggestedName: navigationResponse.response.suggestedFilename,
                                                cookieStore: webView.configuration.websiteDataStore.httpCookieStore)
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    @available(macOS 11.3, *)
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = DownloadManager.shared
    }

    @available(macOS 11.3, *)
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = DownloadManager.shared
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        retryTimer?.invalidate()
        applySettings()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showOffline(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showOffline(error)
    }

    private func showOffline(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 204) { return }
        let message = ns.localizedDescription
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{font:14px -apple-system,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;color:#444;background:#f0f2f5}
        @media (prefers-color-scheme: dark){body{background:#111b21;color:#ccc}}
        div{text-align:center;max-width:420px} button{font-size:14px;padding:6px 18px;margin-top:12px}
        </style></head><body><div><h2>WhatsApp sa nepodarilo načítať</h2><p>\(message)</p>
        <p>Skúsim to znova o 10 sekúnd…</p><button onclick="location.href='https://web.whatsapp.com/'">Skúsiť hneď</button></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            self?.webView.load(URLRequest(url: Self.home))
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.load(URLRequest(url: Self.home))
    }

    // MARK: - UI delegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "blob" || scheme == "data" {
            js("window.__wsur && window.__wsur.saveURL(\(Self.jsString(url.absoluteString)), '')")
        } else if Self.isWhatsApp(url) && url.host?.lowercased() == "web.whatsapp.com" {
            webView.load(URLRequest(url: url))
        } else if scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    /// File picker for <input type=file> – used by WhatsApp's paperclip / "+" button.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.prompt = "Vybrať"
        if let window = view.window {
            panel.beginSheetModal(for: window) { r in completionHandler(r == .OK ? panel.urls : nil) }
        } else {
            panel.begin { r in completionHandler(r == .OK ? panel.urls : nil) }
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "WhatsApp"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "WhatsApp"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Zrušiť")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
}
