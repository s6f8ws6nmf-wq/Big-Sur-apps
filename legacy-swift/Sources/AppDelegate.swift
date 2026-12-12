import Cocoa
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private(set) var main: MainWindowController!
    private var activity: NSObjectProtocol?
    private let recentMenu = NSMenu(title: "Nedávno stiahnuté")

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()
        NSApp.mainMenu = buildMenu()

        NotificationManager.shared.setup()
        NotificationManager.shared.onMessageClicked = { [weak self] jsId, chat in
            self?.main.reveal()
            self?.main.web.notificationClicked(id: jsId, chat: chat)
        }

        main = MainWindowController()
        main.reveal()

        // Keep the WhatsApp connection alive while the window is hidden (no App Nap),
        // otherwise new-message notifications would arrive late.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "WhatsApp musí zostať pripojený kvôli notifikáciám")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        main.reveal()
        return true
    }

    // MARK: - Menu actions

    @objc func showMainWindow(_ sender: Any?) { main.reveal() }
    @objc func reloadPage(_ sender: Any?) { main.web.reload() }

    @objc func resetWhatsAppData(_ sender: Any?) {
        main.reveal()
        let alert = NSAlert()
        alert.messageText = "Vymazať údaje WhatsAppu?"
        alert.informativeText = "Pomôže, keď WhatsApp stále hlási „Sorry, something went wrong“ alebo sa nenačíta. " +
            "Vymažú sa cookies, vyrovnávacia pamäť a prihlásenie – potom znova naskenuješ QR kód v telefóne. " +
            "Správy ostanú v telefóne."
        alert.addButton(withTitle: "Vymazať a načítať znova")
        alert.addButton(withTitle: "Zrušiť")
        guard let window = main.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.main.web.resetAndReload() }
        }
    }
    @objc func zoomIn(_ sender: Any?) { main.web.zoom(by: 0.1) }
    @objc func zoomOut(_ sender: Any?) { main.web.zoom(by: -0.1) }
    @objc func zoomReset(_ sender: Any?) { main.web.zoom(by: 0) }
    @objc func focusSearch(_ sender: Any?) { main.focusSearch() }
    @objc func newChat(_ sender: Any?) { main.reveal(); main.web.newChat() }

    @objc func toggleHideChatList(_ sender: Any?) {
        Settings.hideWhatsAppChatList.toggle()
        main.web.applySettings()
    }
    @objc func toggleNotifications(_ sender: Any?) { Settings.notificationsEnabled.toggle() }
    @objc func togglePreview(_ sender: Any?) { Settings.notificationPreview.toggle() }
    @objc func toggleSound(_ sender: Any?) { Settings.notificationSound.toggle() }
    @objc func testNotification(_ sender: Any?) { NotificationManager.shared.test() }

    @objc func openDownloads(_ sender: Any?) {
        let folder = Settings.downloadFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc func chooseDownloadFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = Settings.downloadFolder
        panel.prompt = "Vybrať"
        panel.message = "Kam sa majú ukladať stiahnuté súbory z WhatsAppu?"
        if panel.runModal() == .OK, let url = panel.url {
            Settings.downloadFolder = url
        }
    }

    @objc func revealRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc func sendFiles(_ sender: Any?) { main.reveal(); main.web.pickAndAttachFiles() }

    @objc func openHelp(_ sender: Any?) {
        if let url = URL(string: "https://github.com/s6f8ws6nmf-wq/Big-Sur-apps#readme") {
            NSWorkspace.shared.open(url)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleHideChatList(_:)):
            menuItem.state = Settings.hideWhatsAppChatList ? .on : .off
        case #selector(toggleNotifications(_:)):
            menuItem.state = Settings.notificationsEnabled ? .on : .off
        case #selector(togglePreview(_:)):
            menuItem.state = Settings.notificationPreview ? .on : .off
        case #selector(toggleSound(_:)):
            menuItem.state = Settings.notificationSound ? .on : .off
        default:
            break
        }
        return true
    }

    // Rebuild "Nedávno stiahnuté" each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let recent = DownloadManager.shared.recent
        if recent.isEmpty {
            let empty = NSMenuItem(title: "Zatiaľ nič", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for url in recent {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(revealRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.image = NSWorkspace.shared.icon(forFile: url.path)
            item.image?.size = NSSize(width: 16, height: 16)
            menu.addItem(item)
        }
    }

    // MARK: - Menu bar

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                     _ mods: NSEvent.ModifierFlags = .command, mine: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        if mine { item.target = self }
        menu.addItem(item)
        return item
    }

    private func top(_ bar: NSMenu, _ title: String) -> NSMenu {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        holder.submenu = menu
        bar.addItem(holder)
        return menu
    }

    private func buildMenu() -> NSMenu {
        let bar = NSMenu()

        // App menu
        let appMenu = top(bar, AppInfo.name)
        add(appMenu, "O aplikácii \(AppInfo.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        appMenu.addItem(.separator())
        let notif = NSMenu(title: "Notifikácie")
        add(notif, "Zapnuté", #selector(toggleNotifications(_:)), mine: true)
        add(notif, "Zobrazovať text správy", #selector(togglePreview(_:)), mine: true)
        add(notif, "Zvuk", #selector(toggleSound(_:)), mine: true)
        notif.addItem(.separator())
        add(notif, "Poslať skúšobnú notifikáciu", #selector(testNotification(_:)), mine: true)
        let notifItem = NSMenuItem(title: "Notifikácie", action: nil, keyEquivalent: "")
        notifItem.submenu = notif
        appMenu.addItem(notifItem)
        appMenu.addItem(.separator())
        add(appMenu, "Skryť \(AppInfo.name)", #selector(NSApplication.hide(_:)), "h")
        add(appMenu, "Skryť ostatné", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(appMenu, "Zobraziť všetko", #selector(NSApplication.unhideAllApplications(_:)))
        appMenu.addItem(.separator())
        add(appMenu, "Ukončiť \(AppInfo.name)", #selector(NSApplication.terminate(_:)), "q")

        // File
        let file = top(bar, "Súbor")
        add(file, "Nový chat", #selector(newChat(_:)), "n", mine: true)
        add(file, "Poslať súbory…", #selector(sendFiles(_:)), "o", mine: true)
        file.addItem(.separator())
        add(file, "Otvoriť priečinok so stiahnutými", #selector(openDownloads(_:)), "l", [.command, .option], mine: true)
        add(file, "Zmeniť priečinok na sťahovanie…", #selector(chooseDownloadFolder(_:)), mine: true)
        let recentItem = NSMenuItem(title: "Nedávno stiahnuté", action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        recentItem.submenu = recentMenu
        file.addItem(recentItem)
        file.addItem(.separator())
        add(file, "Zavrieť okno", #selector(NSWindow.performClose(_:)), "w")

        // Edit (needed so ⌘C / ⌘V / ⌘A work inside WhatsApp)
        let edit = top(bar, "Upraviť")
        add(edit, "Späť", Selector(("undo:")), "z")
        add(edit, "Znova", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Vystrihnúť", #selector(NSText.cut(_:)), "x")
        add(edit, "Kopírovať", #selector(NSText.copy(_:)), "c")
        add(edit, "Vložiť", #selector(NSText.paste(_:)), "v")
        add(edit, "Vložiť ako čistý text", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        add(edit, "Vybrať všetko", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Hľadať konverzáciu", #selector(focusSearch(_:)), "f", mine: true)

        // View
        let view = top(bar, "Zobraziť")
        add(view, "Zobraziť/skryť bočný panel", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control])
        add(view, "Skryť pôvodný zoznam chatov WhatsAppu", #selector(toggleHideChatList(_:)), mine: true)
        view.addItem(.separator())
        add(view, "Obnoviť", #selector(reloadPage(_:)), "r", mine: true)
        add(view, "Vymazať údaje WhatsAppu a načítať znova…", #selector(resetWhatsAppData(_:)), "r", [.command, .option, .shift], mine: true)
        view.addItem(.separator())
        add(view, "Skutočná veľkosť", #selector(zoomReset(_:)), "0", mine: true)
        add(view, "Zväčšiť", #selector(zoomIn(_:)), "+", mine: true)
        let zoomAlt = add(view, "Zväčšiť", #selector(zoomIn(_:)), "=", mine: true)
        zoomAlt.isHidden = true
        zoomAlt.allowsKeyEquivalentWhenHidden = true
        add(view, "Zmenšiť", #selector(zoomOut(_:)), "-", mine: true)
        view.addItem(.separator())
        add(view, "Celá obrazovka", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        // Window
        let window = top(bar, "Okno")
        add(window, "Minimalizovať", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zväčšiť okno", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        add(window, AppInfo.name, #selector(showMainWindow(_:)), "1", mine: true)
        add(window, "Preniesť všetko dopredu", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window

        // Help
        let help = top(bar, "Pomoc")
        add(help, "Návod \(AppInfo.name)", #selector(openHelp(_:)), mine: true)
        NSApp.helpMenu = help

        return bar
    }
}
