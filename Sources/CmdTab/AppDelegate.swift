import AppKit
import Combine
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private weak var quickSnapMenu: NSMenu?
    private weak var openWindowsMenu: NSMenu?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Initialize core services
        _ = WindowManager.shared
        HotkeyManager.shared.delegate = SwitcherPanelController.shared

        setupMainMenu()
        setupMenuBar()
        observeSettingsAndPermissions()

        // Try starting global hotkey event tap & drag-to-snap monitor immediately
        if PermissionsManager.shared.hasAccessibility {
            _ = HotkeyManager.shared.start()
            WindowSnapManager.shared.startMonitoring()
        } else {
            PermissionsManager.shared.startPolling(interval: 1.5)
        }

        if AppSettings.shared.payload.backgroundCapture {
            ScreenCaptureService.shared.startBackgroundCaptureIfNeeded()
        }

        // Open settings window on launch so the user sees the app immediately (and any missing permissions)
        SettingsWindowController.shared.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyManager.shared.stop()
        WindowSnapManager.shared.stopMonitoring()
        ScreenCaptureService.shared.stopBackgroundCapture()
        PermissionsManager.shared.stopPolling()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = CommandURLRouter.handle(url)
        }
    }

    // MARK: - Main Menu

    private func setupMainMenu() {
        func makeItem(
            _ title: String,
            action: Selector,
            keyEquivalent: String = "",
            modifiers: NSEvent.ModifierFlags? = nil,
            target: AnyObject? = nil
        ) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
            if let modifiers {
                item.keyEquivalentModifierMask = modifiers
            }
            item.target = target
            return item
        }

        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "CmdTab")
        appMenu.addItem(makeItem(
            L10n.t("Über CmdTab", "About CmdTab"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:))
        ))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(
            L10n.t("Einstellungen…", "Settings…"),
            action: #selector(openSettingsAction),
            keyEquivalent: ",",
            target: self
        ))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(
            L10n.t("CmdTab ausblenden", "Hide CmdTab"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        ))
        appMenu.addItem(makeItem(
            L10n.t("Andere ausblenden", "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h",
            modifiers: [.command, .option]
        ))
        appMenu.addItem(makeItem(
            L10n.t("Alle einblenden", "Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:))
        ))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(
            L10n.t("CmdTab beenden", "Quit CmdTab"),
            action: #selector(quitAction),
            keyEquivalent: "q",
            target: self
        ))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: L10n.t("Ablage", "File"))
        fileMenu.addItem(makeItem(
            L10n.t("Schließen", "Close"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.t("Bearbeiten", "Edit"))
        editMenu.addItem(makeItem(
            L10n.t("Widerrufen", "Undo"),
            action: Selector(("undo:")),
            keyEquivalent: "z"
        ))
        editMenu.addItem(makeItem(
            L10n.t("Wiederholen", "Redo"),
            action: Selector(("redo:")),
            keyEquivalent: "Z"
        ))
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem(
            L10n.t("Ausschneiden", "Cut"),
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        ))
        editMenu.addItem(makeItem(
            L10n.t("Kopieren", "Copy"),
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        ))
        editMenu.addItem(makeItem(
            L10n.t("Einsetzen", "Paste"),
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        ))
        editMenu.addItem(makeItem(
            L10n.t("Alles auswählen", "Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        ))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.t("Fenster", "Window"))
        windowMenu.addItem(makeItem(
            L10n.t("Minimieren", "Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))
        windowMenu.addItem(makeItem(
            L10n.t("Zoomen", "Zoom"),
            action: #selector(NSWindow.performZoom(_:))
        ))
        windowMenu.addItem(.separator())
        windowMenu.addItem(makeItem(
            L10n.t("Alle nach vorne bringen", "Bring All to Front"),
            action: #selector(NSApplication.arrangeInFront(_:))
        ))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        updateMenuBarVisibility(AppSettings.shared.payload.showMenuBarIcon)
    }

    private func updateMenuBarVisibility(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let button = item.button {
                    let img = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "CmdTab")
                    img?.isTemplate = true
                    button.image = img
                    button.toolTip = "CmdTab"
                }
                item.menu = buildStatusMenu()
                statusItem = item
            } else {
                statusItem?.menu = buildStatusMenu()
            }
        } else {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        let showItem = NSMenuItem(
            title: L10n.t("Wechsler öffnen", "Open Switcher"),
            action: #selector(openSwitcherAction),
            keyEquivalent: ""
        )
        showItem.target = self
        menu.addItem(showItem)

        let searchItem = NSMenuItem(
            title: L10n.t("Fenster suchen…", "Search Windows…"),
            action: #selector(openSearchAction),
            keyEquivalent: ""
        )
        searchItem.target = self
        menu.addItem(searchItem)

        menu.addItem(.separator())

        let quickSnapItem = NSMenuItem(
            title: L10n.t("Schnell-Andocken", "Quick Snap"),
            action: nil,
            keyEquivalent: ""
        )
        let quickSnapSubmenu = NSMenu()
        quickSnapSubmenu.autoenablesItems = false
        quickSnapItem.submenu = quickSnapSubmenu
        self.quickSnapMenu = quickSnapSubmenu
        menu.addItem(quickSnapItem)

        let openWindowsItem = NSMenuItem(
            title: L10n.t("Offene Fenster", "Open Windows"),
            action: nil,
            keyEquivalent: ""
        )
        let openWindowsSubmenu = NSMenu()
        openWindowsSubmenu.autoenablesItems = false
        openWindowsItem.submenu = openWindowsSubmenu
        self.openWindowsMenu = openWindowsSubmenu
        menu.addItem(openWindowsItem)

        let workspacesItem = NSMenuItem(
            title: L10n.t("Arbeitsbereiche", "Workspaces"),
            action: nil,
            keyEquivalent: ""
        )
        let workspacesSubmenu = NSMenu()
        let layouts = AppSettings.shared.payload.workspaceLayouts
        if layouts.isEmpty {
            let emptyItem = NSMenuItem(
                title: L10n.t("Keine Layouts gespeichert", "No layouts saved"),
                action: nil,
                keyEquivalent: ""
            )
            emptyItem.isEnabled = false
            workspacesSubmenu.addItem(emptyItem)
        } else {
            for layout in layouts {
                let title = layout.shortcut.map { "\(layout.name)  (\($0.displayLabel))" } ?? layout.name
                let item = NSMenuItem(
                    title: title,
                    action: #selector(applyWorkspaceLayoutAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = layout.id
                workspacesSubmenu.addItem(item)
            }
        }
        workspacesSubmenu.addItem(.separator())
        let saveCurrentItem = NSMenuItem(
            title: L10n.t("Aktuelles Layout speichern…", "Save Current Layout…"),
            action: #selector(saveCurrentWorkspaceAction),
            keyEquivalent: ""
        )
        saveCurrentItem.target = self
        workspacesSubmenu.addItem(saveCurrentItem)
        workspacesItem.submenu = workspacesSubmenu
        menu.addItem(workspacesItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: L10n.t("Einstellungen…", "Settings…"),
            action: #selector(openSettingsAction),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.t("CmdTab beenden", "Quit CmdTab"),
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func observeSettingsAndPermissions() {
        AppSettings.shared.$payload
            .map(\.showMenuBarIcon)
            .removeDuplicates()
            .sink { [weak self] visible in
                self?.updateMenuBarVisibility(visible)
            }
            .store(in: &cancellables)

        AppSettings.shared.$payload
            .map(\.backgroundCapture)
            .removeDuplicates()
            .sink { enabled in
                if enabled {
                    ScreenCaptureService.shared.startBackgroundCaptureIfNeeded()
                } else {
                    ScreenCaptureService.shared.stopBackgroundCapture()
                }
            }
            .store(in: &cancellables)

        AppSettings.shared.$payload
            .map(\.language)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.setupMainMenu()
                self?.statusItem?.menu = self?.buildStatusMenu()
            }
            .store(in: &cancellables)

        AppSettings.shared.$payload
            .map(\.workspaceLayouts)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.statusItem?.menu = self?.buildStatusMenu()
            }
            .store(in: &cancellables)

        PermissionsManager.shared.$hasAccessibility
            .removeDuplicates()
            .sink { granted in
                if granted {
                    if !HotkeyManager.shared.isRunning {
                        _ = HotkeyManager.shared.start()
                    }
                    WindowSnapManager.shared.startMonitoring()
                    if PermissionsManager.shared.hasScreenRecording {
                        PermissionsManager.shared.stopPolling()
                    }
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        rebuildQuickSnapMenu()
        rebuildOpenWindowsMenu()
    }

    private func rebuildQuickSnapMenu() {
        guard let submenu = quickSnapMenu else { return }
        submenu.removeAllItems()

        let hasAccess = PermissionsManager.shared.hasAccessibility
        let snapSettings = AppSettings.shared.payload.snapping
        let snappingEnabled = snapSettings.isEnabled
        let multiDisplay = NSScreen.screens.count > 1

        let groups: [[SnapAction]] = [
            [.leftHalf, .rightHalf, .topHalf, .bottomHalf],
            [.maximize, .center, .restore, .redoSnap, .toggleSidePanel],
            [.nextDisplay, .previousDisplay]
        ]

        for (groupIndex, actions) in groups.enumerated() {
            if groupIndex > 0 {
                submenu.addItem(.separator())
            }
            for action in actions {
                let shortcutLabel = snapSettings.shortcut(for: action)?.displayLabel
                let title = shortcutLabel.map { "\(action.localizedName)  (\($0))" } ?? action.localizedName
                let item = NSMenuItem(
                    title: title,
                    action: #selector(quickSnapAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = action.rawValue
                var enabled = hasAccess && snappingEnabled
                if action == .nextDisplay || action == .previousDisplay {
                    enabled = enabled && multiDisplay
                }
                item.isEnabled = enabled
                submenu.addItem(item)
            }
        }
    }

    private func rebuildOpenWindowsMenu() {
        guard let submenu = openWindowsMenu else { return }
        submenu.removeAllItems()

        let menuConfig = ShortcutConfig(
            name: "Open Windows Menu",
            holdModifiers: .command,
            triggerKeyCode: 48,
            appFilter: .allApps,
            spaceFilter: .allSpaces,
            screenFilter: .allScreens,
            showMinimized: .show,
            showHidden: .show,
            showFullscreen: .show,
            showWindowlessApps: .hide
        )
        let windows = WindowManager.shared.fetchWindows(for: menuConfig)
        let capped = windows.prefix(25)

        if capped.isEmpty {
            let emptyItem = NSMenuItem(
                title: L10n.t("Keine offenen Fenster", "No open windows"),
                action: nil,
                keyEquivalent: ""
            )
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
            return
        }

        for window in capped {
            var display = window.displayTitle
            if display.count > 48 {
                display = String(display.prefix(47)) + "…"
            }
            if window.isPinned {
                display = "★ " + display
            }
            if window.isMinimized {
                display += " • \(L10n.t("Minimiert", "Minimized"))"
            } else if window.isHidden {
                display += " • \(L10n.t("Ausgeblendet", "Hidden"))"
            }

            let item = NSMenuItem(
                title: display,
                action: #selector(focusMenuWindowAction(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = window
            if let icon = window.appIcon.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            submenu.addItem(item)
        }
    }

    // MARK: - Menu Actions

    @objc private func quickSnapAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = SnapAction(rawValue: raw) else {
            return
        }
        WindowSnapManager.shared.execute(action)
    }

    @objc private func focusMenuWindowAction(_ sender: NSMenuItem) {
        guard let window = sender.representedObject as? WindowInfo else { return }
        WindowManager.shared.focus(window)
    }

    @objc private func openSwitcherAction() {
        SwitcherPanelController.shared.showManually(openSearch: false)
    }

    @objc private func openSearchAction() {
        SwitcherPanelController.shared.showManually(openSearch: true)
    }

    @objc private func openSettingsAction() {
        SettingsWindowController.shared.show()
    }

    @objc private func applyWorkspaceLayoutAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let layout = AppSettings.shared.payload.workspaceLayouts.first(where: { $0.id == id }) else {
            return
        }
        WorkspaceLayoutManager.shared.apply(layout)
    }

    @objc private func saveCurrentWorkspaceAction() {
        SettingsUIState.shared.selectedSection = .workspaces
        SettingsWindowController.shared.show()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    static func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", bundleURL.path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
