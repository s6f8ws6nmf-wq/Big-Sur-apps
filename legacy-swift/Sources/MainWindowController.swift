import Cocoa

private extension NSToolbarItem.Identifier {
    static let downloads = NSToolbarItem.Identifier("downloads")
    static let reload = NSToolbarItem.Identifier("reload")
    static let attach = NSToolbarItem.Identifier("attach")
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    let split = NSSplitViewController()
    let sidebar = SidebarViewController()
    let web = WebViewController()

    private var lastUnread: [String: Int] = [:]
    private var baselineReady = false
    private var titleBadge: Int?
    private var chatSubtitle = ""
    private var repairStatus = ""

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = AppInfo.name
        window.minSize = NSSize(width: 760, height: 500)
        super.init(window: window)

        let sideItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sideItem.minimumThickness = 230
        sideItem.maximumThickness = 420
        sideItem.canCollapse = true
        let contentItem = NSSplitViewItem(viewController: web)
        contentItem.minimumThickness = 500
        split.addSplitViewItem(sideItem)
        split.addSplitViewItem(contentItem)
        split.splitView.autosaveName = "WhatsSurSplit"
        window.contentViewController = split

        let toolbar = NSToolbar(identifier: "WhatsSurToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        window.setContentSize(NSSize(width: 1220, height: 800))
        window.center()
        window.setFrameAutosaveName("WhatsSurMainWindow")
        window.delegate = self

        sidebar.onOpenChat = { [weak self] chat, focusWeb in
            self?.web.openChat(name: chat.name, focus: focusWeb)
        }
        sidebar.onNewChat = { [weak self] in self?.web.newChat() }
        sidebar.onSearch = { [weak self] text in self?.web.searchChats(text) }
        web.onChats = { [weak self] loggedIn, chats in self?.handleChats(loggedIn: loggedIn, chats: chats) }
        web.onTitle = { [weak self] title in self?.handlePageTitle(title) }
        web.onStatus = { [weak self] status in
            self?.repairStatus = status
            self?.updateSubtitle()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func reveal() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func focusSearch() {
        reveal()
        if let item = split.splitViewItems.first, item.isCollapsed {
            item.animator().isCollapsed = false
        }
        sidebar.focusSearch()
    }

    // Closing the window only hides it: WhatsApp stays connected and keeps notifying.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender.styleMask.contains(.fullScreen) {
            sender.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { sender.orderOut(nil) }
        } else {
            sender.orderOut(nil)
        }
        return false
    }

    // MARK: - Chat list from the page

    private func handleChats(loggedIn: Bool, chats: [ChatItem]) {
        sidebar.update(loggedIn: loggedIn, chats: chats)

        let selected = chats.first(where: { $0.selected })
        window?.title = selected?.name ?? AppInfo.name

        let total = chats.reduce(0) { $0 + $1.unread }
        let unreadChats = chats.filter { $0.unread > 0 }.count
        chatSubtitle = !loggedIn ? "Prihlásenie" : (unreadChats == 0 ? "" : "\(unreadChats) neprečítané")
        updateSubtitle()
        if titleBadge == nil {
            NSApp.dockTile.badgeLabel = total > 0 ? "\(total)" : nil
        }

        guard loggedIn else { baselineReady = false; return }
        // Backup notifications: if WhatsApp itself did not raise a notification
        // (e.g. page throttled), notify when a chat's unread counter grows.
        if baselineReady {
            let focused = NSApp.isActive && (window?.isKeyWindow ?? false) && (window?.isVisible ?? false)
            for (index, chat) in chats.enumerated() where chat.unread > 0 && !chat.muted {
                let before = lastUnread[chat.name]
                let grew = before.map { chat.unread > $0 } ?? (index < 3)
                if grew && !(focused && chat.selected) {
                    NotificationManager.shared.fallbackMessage(chat: chat.name, preview: chat.preview, unread: chat.unread)
                }
            }
        }
        for chat in chats { lastUnread[chat.name] = chat.unread }
        baselineReady = true
    }

    private func updateSubtitle() {
        window?.subtitle = repairStatus.isEmpty ? chatSubtitle : repairStatus
    }

    private func handlePageTitle(_ title: String) {
        // WhatsApp sets "(3) WhatsApp" when there are unread chats.
        if let open = title.firstIndex(of: "("), let close = title.firstIndex(of: ")"), open < close,
           let n = Int(title[title.index(after: open)..<close]) {
            titleBadge = n
            NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
        } else if title.contains("WhatsApp") {
            titleBadge = 0
            NSApp.dockTile.badgeLabel = nil
        }
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .attach, .downloads, .reload]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let delegate = NSApp.delegate as? AppDelegate
        func make(_ symbol: String, _ label: String, _ action: Selector) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.label = label
            item.toolTip = label
            item.isBordered = true
            item.target = delegate
            item.action = action
            return item
        }
        switch itemIdentifier {
        case .downloads:
            return make("arrow.down.circle", "Stiahnuté súbory", #selector(AppDelegate.openDownloads(_:)))
        case .reload:
            return make("arrow.clockwise", "Obnoviť", #selector(AppDelegate.reloadPage(_:)))
        case .attach:
            return make("paperclip", "Poslať súbory", #selector(AppDelegate.sendFiles(_:)))
        default:
            return NSToolbarItem(itemIdentifier: itemIdentifier)
        }
    }
}
