import Cocoa
import WebKit

/// Saves files from WhatsApp into the Downloads folder.
/// WhatsApp decrypts media in the page and offers it as a blob: link, so the page script
/// streams the bytes to us in chunks (works on every Big Sur version). Normal http downloads use
/// WKDownload (macOS 11.3+) or URLSession with the page cookies (11.0 – 11.2).
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    private struct PageDownload {
        let url: URL
        let handle: FileHandle
        var written: Int
    }

    private var pageDownloads: [String: PageDownload] = [:]
    private var wkDestinations: [ObjectIdentifier: URL] = [:]
    private(set) var recent: [URL] = []

    // MARK: - Destination

    func uniqueDestination(for suggested: String) -> URL {
        let folder = Settings.downloadFolder
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = suggested
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "WhatsApp súbor" }
        if name.count > 200 { name = String(name.suffix(200)) }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var i = 1
        while fm.fileExists(atPath: url.path) {
            let candidate = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            url = folder.appendingPathComponent(candidate)
            i += 1
        }
        return url
    }

    private func finished(_ url: URL) {
        recent.removeAll { $0 == url }
        recent.insert(url, at: 0)
        if recent.count > 15 { recent.removeLast(recent.count - 15) }
        // Makes the Downloads stack in the Dock bounce, like Safari does.
        DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: url.path)
        NotificationManager.shared.fileDownloaded(url)
    }

    private func failed(_ name: String, _ reason: String) {
        NotificationManager.shared.simple(title: "Sťahovanie zlyhalo", body: name.isEmpty ? reason : "\(name): \(reason)")
    }

    // MARK: - Chunks streamed from the page script

    func handlePage(_ body: [String: Any]) {
        let action = body["action"] as? String ?? ""
        let id = body["id"] as? String ?? ""
        switch action {
        case "start":
            let url = uniqueDestination(for: body["name"] as? String ?? "")
            guard FileManager.default.createFile(atPath: url.path, contents: nil),
                  let handle = try? FileHandle(forWritingTo: url) else {
                failed(url.lastPathComponent, "Súbor sa nedá vytvoriť v \(Settings.downloadFolder.path)")
                return
            }
            pageDownloads[id] = PageDownload(url: url, handle: handle, written: 0)
        case "chunk":
            guard var d = pageDownloads[id], let b64 = body["data"] as? String,
                  let data = Data(base64Encoded: b64) else { return }
            do {
                try d.handle.write(contentsOf: data)
                d.written += data.count
                pageDownloads[id] = d
            } catch {
                pageDownloads.removeValue(forKey: id)
                try? d.handle.close()
                try? FileManager.default.removeItem(at: d.url)
                failed(d.url.lastPathComponent, error.localizedDescription)
            }
        case "end":
            guard let d = pageDownloads.removeValue(forKey: id) else { return }
            try? d.handle.close()
            finished(d.url)
        case "error":
            if let d = pageDownloads.removeValue(forKey: id) {
                try? d.handle.close()
                try? FileManager.default.removeItem(at: d.url)
                failed(d.url.lastPathComponent, body["message"] as? String ?? "")
            } else {
                failed(body["name"] as? String ?? "", body["message"] as? String ?? "")
            }
        default:
            break
        }
    }

    // MARK: - Plain URL download for macOS 11.0 – 11.2 (no WKDownload yet)

    func download(url: URL, suggestedName: String?, cookieStore: WKHTTPCookieStore) {
        cookieStore.getAllCookies { cookies in
            let host = url.host?.lowercased() ?? ""
            let matching = cookies.filter { c in
                let domain = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return host == domain || host.hasSuffix("." + domain)
            }
            var request = URLRequest(url: url)
            HTTPCookie.requestHeaderFields(with: matching).forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
            request.setValue(Settings.userAgent, forHTTPHeaderField: "User-Agent")
            URLSession.shared.downloadTask(with: request) { [weak self] tmp, response, error in
                guard let self = self else { return }
                let name = suggestedName ?? response?.suggestedFilename ?? url.lastPathComponent
                guard let tmp = tmp, error == nil else {
                    DispatchQueue.main.async { self.failed(name, error?.localizedDescription ?? "neznáma chyba") }
                    return
                }
                let dest = self.uniqueDestination(for: name)
                do {
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    DispatchQueue.main.async { self.finished(dest) }
                } catch {
                    DispatchQueue.main.async { self.failed(name, error.localizedDescription) }
                }
            }.resume()
        }
    }
}

@available(macOS 11.3, *)
extension DownloadManager: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let url = uniqueDestination(for: suggestedFilename)
        wkDestinations[ObjectIdentifier(download)] = url
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let url = wkDestinations.removeValue(forKey: ObjectIdentifier(download)) {
            finished(url)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let url = wkDestinations.removeValue(forKey: ObjectIdentifier(download))
        failed(url?.lastPathComponent ?? "", error.localizedDescription)
    }
}
