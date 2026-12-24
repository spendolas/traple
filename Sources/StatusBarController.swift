import Cocoa
import ServiceManagement

class StatusBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem
    private var menu: NSMenu

    private var enableMenuItem: NSMenuItem!
    private var autoMenuItem:   NSMenuItem!
    private var loginMenuItem:  NSMenuItem!
    private var blacklistMenuItem: NSMenuItem!
    private var inputSourcesMenuItem: NSMenuItem!
    private var clipboardMenuItem: NSMenuItem!
    private var verboseLogMenuItem: NSMenuItem!
    private var perAppMemoryMenuItem: NSMenuItem!
    private var updateMenuItem: NSMenuItem!
    private var autoUpdateMenuItem: NSMenuItem!

    private var capturedFrontApp: NSRunningApplication?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu = NSMenu()
        super.init()
        menu.delegate = self
        buildMenu()
        statusItem.menu = menu
        updateIcon(enabled: KeyboardMonitor.shared.isEnabled)
        SourceUpdater.shared.onChange = { [weak self] in self?.refreshUpdateItem() }
        refreshUpdateItem()
    }

    // Capture front app right before menu opens — once Traple's menu is open,
    // frontmostApplication may shift, so snapshot here.
    func menuWillOpen(_ menu: NSMenu) {
        if menu === self.menu {
            capturedFrontApp = NSWorkspace.shared.frontmostApplication
            let id = capturedFrontApp?.bundleIdentifier
            let name = capturedFrontApp?.localizedName ?? id ?? "current app"
            let inList = id.map { KeyboardMonitor.shared.blacklist.contains($0) } ?? false
            blacklistMenuItem.title = inList
                ? "Re-enable for \(name)"
                : "Disable for \(name)"
            blacklistMenuItem.isEnabled = (id != nil) && id != Bundle.main.bundleIdentifier
            rebuildInputSourcesMenu()
        }
    }

    private func rebuildInputSourcesMenu() {
        let sub = NSMenu()
        let sources = InputSourceManager.shared.enabledKeyboardSources()
        for locale in ["en", "ru", "es"] {
            let label: String = ["en": "English", "ru": "Russian", "es": "Spanish"][locale] ?? locale
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            let inner = NSMenu()
            inner.delegate = self

            let current = InputSourceManager.shared.overrideID(forLocale: locale)

            let auto = NSMenuItem(title: "Auto",
                                  action: #selector(setInputSourceOverride(_:)),
                                  keyEquivalent: "")
            auto.target = self
            auto.representedObject = ["locale": locale, "id": ""] as NSDictionary
            auto.state = (current == nil) ? .on : .off
            inner.addItem(auto)
            inner.addItem(.separator())

            for src in sources {
                let mi = NSMenuItem(title: src.name,
                                    action: #selector(setInputSourceOverride(_:)),
                                    keyEquivalent: "")
                mi.target = self
                mi.representedObject = ["locale": locale, "id": src.id] as NSDictionary
                mi.state = (current == src.id) ? .on : .off
                inner.addItem(mi)
            }
            item.submenu = inner
            sub.addItem(item)
        }
        inputSourcesMenuItem.submenu = sub
    }

    // MARK: - Menu

    private func buildMenu() {
        let titleItem = NSMenuItem(title: "Traple", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        menu.addItem(.separator())

        enableMenuItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        enableMenuItem.target = self
        enableMenuItem.state = KeyboardMonitor.shared.isEnabled ? .on : .off
        menu.addItem(enableMenuItem)

        autoMenuItem = NSMenuItem(title: "Auto-detect language", action: #selector(toggleAuto), keyEquivalent: "")
        autoMenuItem.target = self
        autoMenuItem.state = KeyboardMonitor.shared.autoDetect ? .on : .off
        menu.addItem(autoMenuItem)

        menu.addItem(.separator())

        blacklistMenuItem = NSMenuItem(title: "Disable for current app",
                                       action: #selector(toggleBlacklistForCapturedApp),
                                       keyEquivalent: "")
        blacklistMenuItem.target = self
        menu.addItem(blacklistMenuItem)

        menu.addItem(.separator())

        inputSourcesMenuItem = NSMenuItem(title: "Input Sources", action: nil, keyEquivalent: "")
        inputSourcesMenuItem.submenu = NSMenu()
        menu.addItem(inputSourcesMenuItem)

        // --- Advanced submenu ---
        let advancedItem = NSMenuItem(title: "Advanced", action: nil, keyEquivalent: "")
        let advanced = NSMenu()

        clipboardMenuItem = NSMenuItem(title: "Paste mode",
                                       action: #selector(toggleClipboard),
                                       keyEquivalent: "")
        clipboardMenuItem.target = self
        clipboardMenuItem.state = KeyboardMonitor.shared.useClipboardInjection ? .on : .off
        advanced.addItem(clipboardMenuItem)

        perAppMemoryMenuItem = NSMenuItem(title: "Per-app layout memory",
                                          action: #selector(togglePerAppMemory),
                                          keyEquivalent: "")
        perAppMemoryMenuItem.target = self
        perAppMemoryMenuItem.state = KeyboardMonitor.shared.perAppLayoutMemory ? .on : .off
        advanced.addItem(perAppMemoryMenuItem)

        verboseLogMenuItem = NSMenuItem(title: "Verbose logging",
                                        action: #selector(toggleVerboseLog),
                                        keyEquivalent: "")
        verboseLogMenuItem.target = self
        verboseLogMenuItem.state = KeyboardMonitor.shared.verboseLogging ? .on : .off
        advanced.addItem(verboseLogMenuItem)

        autoUpdateMenuItem = NSMenuItem(title: "Check for updates automatically",
                                        action: #selector(toggleAutoUpdate),
                                        keyEquivalent: "")
        autoUpdateMenuItem.target = self
        autoUpdateMenuItem.state = SourceUpdater.shared.autoCheck ? .on : .off
        advanced.addItem(autoUpdateMenuItem)

        advanced.addItem(.separator())

        let helpItem = NSMenuItem(title: "Accessibility Permissions…",
                                  action: #selector(openAccessibility),
                                  keyEquivalent: "")
        helpItem.target = self
        advanced.addItem(helpItem)

        advancedItem.submenu = advanced
        menu.addItem(advancedItem)

        menu.addItem(.separator())

        loginMenuItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        loginMenuItem.target = self
        loginMenuItem.state = isLoginEnabled() ? .on : .off
        menu.addItem(loginMenuItem)

        updateMenuItem = NSMenuItem(title: "Check for Updates…", action: #selector(updateClicked), keyEquivalent: "")
        updateMenuItem.target = self
        menu.addItem(updateMenuItem)

        menu.addItem(.separator())

        // A custom action (not NSApplication.terminate:) so newer macOS doesn't
        // add its automatic icon to the standard Quit item.
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func toggleEnabled() {
        KeyboardMonitor.shared.isEnabled.toggle()
        let enabled = KeyboardMonitor.shared.isEnabled
        enableMenuItem.state = enabled ? .on : .off
        updateIcon(enabled: enabled)
    }

    @objc private func toggleAuto() {
        KeyboardMonitor.shared.autoDetect.toggle()
        autoMenuItem.state = KeyboardMonitor.shared.autoDetect ? .on : .off
    }

    // One row: "Check for Updates…" normally; once an update is waiting it
    // becomes "Restart to Update" and a click installs.
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func updateClicked() {
        if case .available = SourceUpdater.shared.state {
            SourceUpdater.shared.install()
        } else {
            SourceUpdater.shared.check(manual: true)
        }
    }

    @objc private func toggleAutoUpdate() {
        SourceUpdater.shared.autoCheck.toggle()
        autoUpdateMenuItem.state = SourceUpdater.shared.autoCheck ? .on : .off
    }

    private func refreshUpdateItem() {
        guard let item = updateMenuItem else { return }
        item.toolTip = nil
        item.image = nil
        switch SourceUpdater.shared.state {
        case .checking: item.title = "Checking for Updates…"; item.isEnabled = false
        case .updating: item.title = "Updating…"; item.isEnabled = false
        case .available(_, let subjects, _):
            item.title = "Restart to Update"
            item.isEnabled = true
            item.image = StatusBarController.templateImage("menu_download", points: 14)
            item.toolTip = subjects.joined(separator: "\n")
        default: item.title = "Check for Updates…"; item.isEnabled = true
        }
    }

    @objc private func toggleClipboard() {
        KeyboardMonitor.shared.useClipboardInjection.toggle()
        clipboardMenuItem.state = KeyboardMonitor.shared.useClipboardInjection ? .on : .off
    }

    @objc private func toggleVerboseLog() {
        KeyboardMonitor.shared.verboseLogging.toggle()
        verboseLogMenuItem.state = KeyboardMonitor.shared.verboseLogging ? .on : .off
    }

    @objc private func togglePerAppMemory() {
        KeyboardMonitor.shared.perAppLayoutMemory.toggle()
        perAppMemoryMenuItem.state = KeyboardMonitor.shared.perAppLayoutMemory ? .on : .off
    }

    @objc private func setInputSourceOverride(_ sender: NSMenuItem) {
        guard let dict = sender.representedObject as? NSDictionary,
              let locale = dict["locale"] as? String,
              let id = dict["id"] as? String else { return }
        InputSourceManager.shared.setOverride(id.isEmpty ? nil : id, forLocale: locale)
    }

    @objc private func toggleBlacklistForCapturedApp() {
        guard let id = capturedFrontApp?.bundleIdentifier else { return }
        if KeyboardMonitor.shared.blacklist.contains(id) {
            KeyboardMonitor.shared.blacklist.remove(id)
        } else {
            KeyboardMonitor.shared.blacklist.insert(id)
        }
    }

    @objc private func toggleLogin() {
        let newState = loginMenuItem.state == .off
        setLoginEnabled(newState)
        loginMenuItem.state = newState ? .on : .off
    }

    @objc private func openAccessibility() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - Icon

    /// Lucide icons rendered by tools/make_icons.swift, bundled as template PNGs.
    private static func templateImage(_ name: String, points: CGFloat) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: points, height: points)
        img.isTemplate = true
        return img
    }

    func updateStatus(enabled: Bool) {
        updateIcon(enabled: enabled)
        enableMenuItem?.state = enabled ? .on : .off
    }

    private func updateIcon(enabled: Bool) {
        if let button = statusItem.button {
            if let img = StatusBarController.templateImage(enabled ? "statusicon" : "statusicon_off", points: 18)
                ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Traple") {
                img.isTemplate = true
                button.image = img
                button.title = ""
                button.alphaValue = enabled ? 1.0 : 0.6
            } else {
                button.title = enabled ? "⌨" : "⌨̶"
            }
        }
    }

    // MARK: - Launch at login

    private func isLoginEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        } else {
            return FileManager.default.fileExists(atPath: launchAgentPlistPath())
        }
    }

    private func setLoginEnabled(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled { try SMAppService.mainApp.register() }
                else        { try SMAppService.mainApp.unregister() }
            } catch {
                showAlert("Launch at Login", message: error.localizedDescription)
            }
        } else {
            if enabled { writeLaunchAgentPlist() }
            else { try? FileManager.default.removeItem(atPath: launchAgentPlistPath()) }
        }
    }

    private func launchAgentPlistPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/LaunchAgents/com.traple.app.plist"
    }

    private func writeLaunchAgentPlist() {
        guard let rawPath = Bundle.main.executablePath else { return }
        let execPath = rawPath
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>com.traple.app</string>
            <key>ProgramArguments</key>
            <array><string>\(execPath)</string></array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <false/>
        </dict>
        </plist>
        """
        let path = launchAgentPlistPath()
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? plist.write(toFile: path, atomically: true, encoding: .utf8)
        Process.launchedProcess(launchPath: "/bin/launchctl", arguments: ["load", path])
    }

    private func showAlert(_ title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
