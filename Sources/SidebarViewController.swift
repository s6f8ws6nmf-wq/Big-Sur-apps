import Cocoa

struct ChatItem: Equatable {
    var name: String
    var preview: String
    var time: String
    var unread: Int
    var selected: Bool
    var avatar: String
    var muted: Bool
    var pinned: Bool

    init?(_ d: [String: Any]) {
        guard let n = d["name"] as? String, !n.isEmpty else { return nil }
        name = n
        preview = d["preview"] as? String ?? ""
        time = d["time"] as? String ?? ""
        unread = (d["unread"] as? NSNumber)?.intValue ?? 0
        selected = (d["selected"] as? NSNumber)?.boolValue ?? false
        avatar = d["avatar"] as? String ?? ""
        muted = (d["muted"] as? NSNumber)?.boolValue ?? false
        pinned = (d["pinned"] as? NSNumber)?.boolValue ?? false
    }
}

/// Native sidebar with recent conversations (in the style of a source-list sidebar).
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onOpenChat: ((ChatItem, Bool) -> Void)?
    var onNewChat: (() -> Void)?
    var onSearch: ((String) -> Void)?

    private enum Row {
        case header(String)
        case chat(ChatItem)
    }

    private var chats: [ChatItem] = []
    private var rows: [Row] = []
    private var loggedIn = false
    private var suppressSelection = false
    private var usedPageSearch = false

    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let search = NSSearchField()
    private let placeholder = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(labelWithString: "")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 700))

        let newButton = NSButton(title: "Nový chat",
                                 image: NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil) ?? NSImage(),
                                 target: self, action: #selector(newChatPressed))
        newButton.imagePosition = .imageLeading
        newButton.bezelStyle = .rounded
        newButton.controlSize = .large

        search.placeholderString = "Hľadať konverzáciu"
        search.delegate = self
        search.sendsWholeSearchString = true
        search.target = self
        search.action = #selector(searchSubmitted)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chat"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.selectionHighlightStyle = .sourceList
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.focusRingType = .none

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        placeholder.font = .systemFont(ofSize: 12)

        status.font = .systemFont(ofSize: 11)
        status.textColor = .tertiaryLabelColor
        status.lineBreakMode = .byTruncatingTail

        for v in [newButton, search, scroll, placeholder, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        let guide = root.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            newButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 10),
            newButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            newButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),

            search.topAnchor.constraint(equalTo: newButton.bottomAnchor, constant: 10),
            search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),

            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -6),

            placeholder.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            placeholder.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            placeholder.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        view = root
        refreshPlaceholder()
    }

    func focusSearch() {
        view.window?.makeFirstResponder(search)
    }

    // MARK: - Data

    func update(loggedIn: Bool, chats newChats: [ChatItem]) {
        self.loggedIn = loggedIn
        guard newChats != chats || rows.isEmpty != newChats.isEmpty else {
            refreshPlaceholder()
            return
        }
        chats = newChats
        rebuildRows()
    }

    private func rebuildRows() {
        let query = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = query.isEmpty || usedPageSearch ? chats : chats.filter {
            $0.name.lowercased().contains(query) || $0.preview.lowercased().contains(query)
        }
        let pinned = visible.filter { $0.pinned }
        let unread = visible.filter { !$0.pinned && $0.unread > 0 }
        let rest = visible.filter { !$0.pinned && $0.unread == 0 }

        var newRows: [Row] = []
        if !pinned.isEmpty { newRows.append(.header("Pripnuté")); newRows += pinned.map { Row.chat($0) } }
        if !unread.isEmpty { newRows.append(.header("Neprečítané")); newRows += unread.map { Row.chat($0) } }
        if !rest.isEmpty { newRows.append(.header("Posledné")); newRows += rest.map { Row.chat($0) } }
        rows = newRows

        suppressSelection = true
        table.reloadData()
        if let idx = rows.firstIndex(where: { if case .chat(let c) = $0 { return c.selected } else { return false } }) {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        suppressSelection = false
        refreshPlaceholder()
    }

    private func refreshPlaceholder() {
        if !loggedIn {
            placeholder.stringValue = "Prihlás sa: v aplikácii WhatsApp v telefóne otvor Prepojené zariadenia a naskenuj QR kód vpravo."
            placeholder.isHidden = false
            status.stringValue = "Čaká sa na prihlásenie…"
        } else if rows.isEmpty {
            placeholder.stringValue = chats.isEmpty ? "Načítavajú sa konverzácie…" : "Nič sa nenašlo. Stlač Enter a hľadaj vo WhatsAppe."
            placeholder.isHidden = false
            status.stringValue = "Pripojené"
        } else {
            placeholder.isHidden = true
            let unread = chats.filter { $0.unread > 0 }.count
            status.stringValue = unread > 0 ? "Pripojené · \(unread) neprečítané" : "Pripojené"
        }
    }

    // MARK: - Actions

    @objc private func newChatPressed() { onNewChat?() }

    @objc private func searchSubmitted() {
        let text = search.stringValue.trimmingCharacters(in: .whitespaces)
        // Enter → search inside WhatsApp itself (finds chats not currently loaded).
        usedPageSearch = !text.isEmpty
        onSearch?(text)
        rebuildRows()
    }

    func controlTextDidChange(_ obj: Notification) {
        if search.stringValue.isEmpty && usedPageSearch {
            usedPageSearch = false
            onSearch?("")
        }
        rebuildRows()
    }

    @objc private func rowClicked() {
        let r = table.clickedRow
        guard r >= 0, r < rows.count, case .chat(let chat) = rows[r] else { return }
        onOpenChat?(chat, true)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelection else { return }
        let r = table.selectedRow
        guard r >= 0, r < rows.count, case .chat(let chat) = rows[r] else { return }
        onOpenChat?(chat, false)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .chat = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 26 }
        return 54
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let id = NSUserInterfaceItemIdentifier("header")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? HeaderCellView) ?? HeaderCellView()
            cell.identifier = id
            cell.label.stringValue = title
            return cell
        case .chat(let chat):
            let id = NSUserInterfaceItemIdentifier("chatCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? ChatCellView) ?? ChatCellView()
            cell.identifier = id
            cell.configure(chat)
            return cell
        }
    }
}

// MARK: - Cells

final class HeaderCellView: NSTableCellView {
    let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

final class BadgeView: NSView {
    let label = NSTextField(labelWithString: "")
    var muted = false { didSet { needsDisplay = true } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        label.font = .systemFont(ofSize: 10.5, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 18),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -5),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = (muted ? NSColor.systemGray : NSColor.systemGreen).cgColor
    }
}

final class ChatCellView: NSTableCellView {
    private let avatar = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let previewLabel = NSTextField(labelWithString: "")
    private let badge = BadgeView()
    private var avatarURL = ""
    private var hasUnread = false

    init() {
        super.init(frame: .zero)
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = 17
        avatar.layer?.masksToBounds = true
        avatar.imageScaling = .scaleProportionallyUpOrDown

        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeLabel.font = .systemFont(ofSize: 11)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        previewLabel.font = .systemFont(ofSize: 12)
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)

        for v in [avatar, nameLabel, timeLabel, previewLabel, badge] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        textField = nameLabel
        imageView = avatar

        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 34),
            avatar.heightAnchor.constraint(equalToConstant: 34),

            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 9),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),

            timeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: 6),
            timeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            timeLabel.firstBaselineAnchor.constraint(equalTo: nameLabel.firstBaselineAnchor),

            previewLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            previewLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            previewLabel.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor, constant: -6),

            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            badge.centerYAnchor.constraint(equalTo: previewLabel.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ chat: ChatItem) {
        hasUnread = chat.unread > 0
        nameLabel.stringValue = chat.name
        nameLabel.font = .systemFont(ofSize: 13, weight: hasUnread ? .bold : .medium)
        timeLabel.stringValue = chat.time
        var preview = chat.preview
        if chat.muted { preview = "🔕 " + preview }
        previewLabel.stringValue = preview
        badge.label.stringValue = chat.unread > 0 ? (chat.unread > 999 ? "999+" : "\(chat.unread)") : ""
        badge.isHidden = chat.unread == 0
        badge.muted = chat.muted
        toolTip = chat.preview.isEmpty ? chat.name : "\(chat.name)\n\(chat.preview)"
        applyColors()

        avatarURL = chat.avatar
        avatar.image = AvatarStore.placeholder(for: chat.name)
        if !chat.avatar.isEmpty {
            let wanted = chat.avatar
            AvatarStore.shared.image(for: wanted) { [weak self] img in
                guard let self = self, self.avatarURL == wanted, let img = img else { return }
                self.avatar.image = img
            }
        }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let emphasized = backgroundStyle == .emphasized
        nameLabel.textColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        previewLabel.textColor = emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.85) : .secondaryLabelColor
        timeLabel.textColor = emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.85)
            : (hasUnread ? .systemGreen : .secondaryLabelColor)
    }
}

// MARK: - Avatars

final class AvatarStore {
    static let shared = AvatarStore()
    private let cache = NSCache<NSString, NSImage>()
    private var waiting: [String: [(NSImage?) -> Void]] = [:]
    private static var placeholders: [String: NSImage] = [:]

    func image(for url: String, completion: @escaping (NSImage?) -> Void) {
        if let img = cache.object(forKey: url as NSString) { completion(img); return }
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            completion(nil); return
        }
        if waiting[url] != nil { waiting[url]?.append(completion); return }
        waiting[url] = [completion]
        var req = URLRequest(url: u, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        req.setValue(Settings.userAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            let img = data.flatMap { NSImage(data: $0) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let img = img { self.cache.setObject(img, forKey: url as NSString) }
                let callbacks = self.waiting.removeValue(forKey: url) ?? []
                callbacks.forEach { $0(img) }
            }
        }.resume()
    }

    static func placeholder(for name: String) -> NSImage {
        if let cached = placeholders[name] { return cached }
        let letters = name.split(separator: " ").prefix(2).compactMap { word -> String? in
            guard let ch = word.first, ch.isLetter || ch.isNumber else { return nil }
            return String(ch)
        }.joined().uppercased()
        let text = letters.isEmpty ? String(name.prefix(1)) : letters
        let palette: [NSColor] = [.systemTeal, .systemGreen, .systemBlue, .systemOrange,
                                  .systemPink, .systemPurple, .systemIndigo, .systemBrown]
        var hash = 0
        for u in name.unicodeScalars { hash = (hash &* 31 &+ Int(u.value)) & 0x7fff_ffff }
        let color = palette[hash % palette.count]
        let img = NSImage(size: NSSize(width: 68, height: 68), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 26, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let str = text as NSString
            let size = str.size(withAttributes: attrs)
            str.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
            return true
        }
        placeholders[name] = img
        return img
    }
}
