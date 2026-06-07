import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let blocker = EdgeBlocker()
    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?

    private enum Defaults {
        static let enabled = "enabled"
        static let edgeInset = "edgeInset"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MEZLog.log("launched; accessibility trusted=%@",
              isAccessibilityTrusted(prompt: false) ? "yes" : "no")
        UserDefaults.standard.register(defaults: [
            Defaults.enabled: true,
            Defaults.edgeInset: 2,
        ])
        blocker.edgeInset = CGFloat(UserDefaults.standard.integer(forKey: Defaults.edgeInset))

        setupStatusItem()

        // Recompute the blocked spans whenever displays are added/removed/rearranged.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil)

        if UserDefaults.standard.bool(forKey: Defaults.enabled) {
            enableBlocking()
        }
        rebuildMenu()
    }

    // MARK: Status item / menu

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.bottomthird.inset.filled",
                                accessibilityDescription: "Mouse Exclusion Zone")
            image?.isTemplate = true
            button.image = image
        }
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let trusted = isAccessibilityTrusted(prompt: false)
        let statusText: String
        if !trusted {
            statusText = "Needs Accessibility permission"
        } else if blocker.isRunning {
            statusText = "Blocking bottom edges"
        } else {
            statusText = "Paused"
        }
        let statusLine = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        if trusted {
            let toggle = NSMenuItem(title: blocker.isRunning ? "Pause" : "Resume",
                                    action: #selector(toggleBlocking),
                                    keyEquivalent: "")
            toggle.target = self
            menu.addItem(toggle)
        } else {
            let grant = NSMenuItem(title: "Grant Accessibility Permission…",
                                   action: #selector(requestPermission),
                                   keyEquivalent: "")
            grant.target = self
            menu.addItem(grant)
        }

        // Edge margin submenu (how many points to reserve above the bottom).
        let marginItem = NSMenuItem(title: "Edge Margin", action: nil, keyEquivalent: "")
        let marginMenu = NSMenu()
        for px in [2, 3, 4, 5, 8] {
            let item = NSMenuItem(title: "\(px) px",
                                  action: #selector(setEdgeInset(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = px
            item.state = (Int(blocker.edgeInset) == px) ? .on : .off
            marginMenu.addItem(item)
        }
        marginItem.submenu = marginMenu
        menu.addItem(marginItem)

        let loginItem = NSMenuItem(title: "Start at Login",
                                   action: #selector(toggleLoginItem),
                                   keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    // MARK: Actions

    @objc private func toggleBlocking() {
        if blocker.isRunning {
            blocker.stop()
            UserDefaults.standard.set(false, forKey: Defaults.enabled)
        } else {
            enableBlocking()
            UserDefaults.standard.set(true, forKey: Defaults.enabled)
        }
        rebuildMenu()
    }

    @objc private func setEdgeInset(_ sender: NSMenuItem) {
        blocker.edgeInset = CGFloat(sender.tag)
        UserDefaults.standard.set(sender.tag, forKey: Defaults.edgeInset)
        rebuildMenu()
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            presentError("Could not change Start at Login setting", error)
        }
        rebuildMenu()
    }

    @objc private func requestPermission() {
        _ = isAccessibilityTrusted(prompt: true)
        startPermissionPolling()
    }

    @objc private func screensChanged() {
        blocker.recomputeBlockedEdges()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Permission handling

    private func enableBlocking() {
        guard isAccessibilityTrusted(prompt: false) else {
            MEZLog.log("not trusted yet; waiting for Accessibility permission (polling 1/s)")
            startPermissionPolling()
            return
        }
        if !blocker.start() {
            // Tap creation failed despite being trusted; retry shortly.
            startPermissionPolling()
        }
    }

    /// Polls until Accessibility is granted, then starts the tap. macOS does not
    /// notify us when the user flips the switch, so polling is the pragmatic path.
    private func startPermissionPolling() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.isAccessibilityTrusted(prompt: false), self.blocker.start() {
                MEZLog.log("accessibility granted; tap started")
                self.permissionTimer?.invalidate()
                self.permissionTimer = nil
                self.rebuildMenu()
            }
        }
    }

    private func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    private func presentError(_ message: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
