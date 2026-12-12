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
    /// Short status for the window subtitle while the app repairs the connection ("" = none).
    var onStatus: ((String) -> Void)?
    private var titleObservation: NSKeyValueObservation?
    private var retryTimer: Timer?

    /// HTTP status of the last main-frame response from WhatsApp.
    private var mainStatus = 0
    /// How many repair steps were tried since WhatsApp last loaded correctly.
    private var repairStep = 0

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
                NSLog("WhatsApp Big Sur: missing %@.js in app bundle", name)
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
        NSLog("WhatsApp Big Sur: WebKit branch %@, User-Agent #%ld: %@",
              WebKitInfo.branch.map { String($0) } ?? "?", Settings.userAgentIndex, Settings.userAgent ?? "(WebKit default)")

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
        web.load(Self.request(Self.home))
    }

    /// Request for a WhatsApp page. On WebKit older than Safari 16.4 it adds the fetch-metadata
    /// headers that current browsers send with every page load (and Safari 16.4+ sends itself),
    /// so the request looks like it comes from the browser the User-Agent names.
    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        if WebKitInfo.lacksFetchMetadata && Settings.userAgent != nil {
            r.setValue("document", forHTTPHeaderField: "Sec-Fetch-Dest")
            r.setValue("navigate", forHTTPHeaderField: "Sec-Fetch-Mode")
            r.setValue("none", forHTTPHeaderField: "Sec-Fetch-Site")
            r.setValue("?1", forHTTPHeaderField: "Sec-Fetch-User")
        }
        return r
    }

    private func loadHome() {
        retryTimer?.invalidate()
        webView.load(Self.request(Self.home))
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
            loadHome()
        }
    }

    // MARK: - Repairing "Sorry, something went wrong"

    /// Runs after each WhatsApp page load: is it the real WhatsApp app, or WhatsApp's error page?
    private static let pageCheckJS = """
    (function () {
      var text = ((document.body && document.body.innerText) || '') + ' ' + document.title;
      return {
        app: !!document.getElementById('app'),
        loggedIn: !!document.getElementById('pane-side'),
        error: /something went wrong|nie(č|c)o sa pokazilo|n(ě|e)co se pokazilo|we.re working on getting this fixed/i.test(text)
      };
    })()
    """

    private func checkLoadedPage() {
        guard let url = webView.url, Self.isWhatsApp(url) else { return }
        let status = mainStatus
        webView.evaluateJavaScript(Self.pageCheckJS) { [weak self] result, _ in
            guard let self = self else { return }
            let r = result as? [String: Any] ?? [:]
            let hasApp = (r["app"] as? NSNumber)?.boolValue ?? false
            let errorText = (r["error"] as? NSNumber)?.boolValue ?? false
            let loggedIn = (r["loggedIn"] as? NSNumber)?.boolValue ?? false
            // The error can be the server's page or one WhatsApp's own script draws inside #app.
            if !loggedIn && (errorText || (!hasApp && status >= 400)) {
                NSLog("WhatsApp Big Sur: WhatsApp error page (HTTP %ld) with User-Agent #%ld", status, Settings.userAgentIndex)
                self.repair()
            } else if hasApp && !errorText {
                if self.repairStep > 0 {
                    NSLog("WhatsApp Big Sur: WhatsApp loads again with User-Agent #%ld", Settings.userAgentIndex)
                }
                self.repairStep = 0
                self.onStatus?("")
            }
        }
    }

    /// Step by step: 1) throw away cookies, cache and service worker (keeps the login),
    /// 2+) try the next browser identity, last) explain and try again in a minute.
    private func repair() {
        repairStep += 1
        let candidates = Settings.userAgentCandidates
        if repairStep == 1 {
            onStatus?("Opravujem pripojenie…")
            Self.clearWhatsAppData(keepLogin: true) { [weak self] in self?.loadHome() }
        } else if repairStep <= candidates.count {
            onStatus?("Opravujem pripojenie (\(repairStep)/\(candidates.count))…")
            let next = (Settings.userAgentIndex + 1) % candidates.count
            Settings.userAgentIndex = next
            webView.customUserAgent = candidates[next]
            NSLog("WhatsApp Big Sur: trying User-Agent #%ld: %@", next, candidates[next] ?? "(WebKit default)")
            Self.clearWhatsAppData(keepLogin: true) { [weak self] in self?.loadHome() }
        } else {
            repairStep = 0
            onStatus?("WhatsApp nedostupný")
            if WebKitInfo.isTooOld {
                let v = WebKitInfo.safariVersion ?? "staršie"
                showMessage(title: "Safari \(v) je na WhatsApp Web príliš staré",
                            text: "Táto aplikácia používa Safari, ktoré je v systéme Macu (WebKit \(WebKitInfo.rawVersion)). " +
                                  "Dnešný WhatsApp Web s ním už nefunguje a server odpovedá „Sorry, something went wrong“. " +
                                  "Oprava: Apple menu → Systémové nastavenia → Aktualizácia softvéru → nainštaluj macOS Big Sur 11.7.10 " +
                                  "a potom Safari 16.6 (je zadarmo, aj pre Big Sur). Potom aplikáciu znova otvor.",
                            retry: 120)
                return
            }
            showMessage(title: "WhatsApp hlási chybu",
                        text: "Server WhatsAppu odpovedal „Sorry, something went wrong“ a automatická oprava nepomohla. " +
                              "Môže ísť o dočasný výpadok na strane WhatsAppu. Ak to trvá dlhšie, použi menu " +
                              "Zobraziť → Vymazať údaje WhatsAppu a načítať znova.",
                        retry: 60)
        }
    }

    /// Removes WhatsApp's website data. keepLogin = keep IndexedDB/localStorage, where WhatsApp
    /// keeps the linked-device login; everything else (cookies, caches, service worker) goes.
    static func clearWhatsAppData(keepLogin: Bool, completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default()
        var types = WKWebsiteDataStore.allWebsiteDataTypes()
        if keepLogin {
            types.remove(WKWebsiteDataTypeIndexedDBDatabases)
            types.remove(WKWebsiteDataTypeLocalStorage)
            types.remove(WKWebsiteDataTypeSessionStorage)
        }
        store.fetchDataRecords(ofTypes: types) { records in
            let mine = records.filter {
                let n = $0.displayName.lowercased()
                return n.contains("whatsapp") || n == "wa.me"
            }
            store.removeData(ofTypes: types, for: mine) {
                NSLog("WhatsApp Big Sur: cleared %@ data of %ld site(s)", keepLogin ? "temporary" : "all", mine.count)
                completion()
            }
        }
    }

    /// Menu "Vymazať údaje WhatsAppu a načítať znova" – full reset, the user signs in again.
    func resetAndReload() {
        repairStep = 0
        Settings.userAgentIndex = 0
        webView.customUserAgent = Settings.userAgent
        onStatus?("Vymazávam údaje…")
        Self.clearWhatsAppData(keepLogin: false) { [weak self] in
            self?.onStatus?("")
            self?.loadHome()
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
            if let error = error { NSLog("WhatsApp Big Sur JS error: %@", error.localizedDescription) }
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
            NSLog("WhatsApp Big Sur page: %@", String(describing: message.body))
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
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse,
           let url = http.url, Self.isWhatsApp(url) {
            mainStatus = http.statusCode
        }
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
        checkLoadedPage()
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
        showMessage(title: "WhatsApp sa nepodarilo načítať", text: ns.localizedDescription, retry: 10)
    }

    private func showMessage(title: String, text: String, retry seconds: Int) {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{font:14px -apple-system,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;color:#444;background:#f0f2f5}
        @media (prefers-color-scheme: dark){body{background:#111b21;color:#ccc}}
        div{text-align:center;max-width:460px} button{font-size:14px;padding:6px 18px;margin-top:12px}
        </style></head><body><div><h2>\(esc(title))</h2><p>\(esc(text))</p>
        <p>Skúsim to znova o \(seconds) sekúnd…</p><button onclick="location.href='https://web.whatsapp.com/'">Skúsiť hneď</button></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: false) { [weak self] _ in
            self?.loadHome()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadHome()
    }

    // MARK: - UI delegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "blob" || scheme == "data" {
            js("window.__wsur && window.__wsur.saveURL(\(Self.jsString(url.absoluteString)), '')")
        } else if Self.isWhatsApp(url) && url.host?.lowercased() == "web.whatsapp.com" {
            webView.load(Self.request(url))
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
