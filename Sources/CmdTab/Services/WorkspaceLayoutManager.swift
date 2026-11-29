import AppKit
import ApplicationServices
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _CmdTabWorkspaceGetWindowID(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

@MainActor
final class WorkspaceLayoutManager: ObservableObject {
    static let shared = WorkspaceLayoutManager()

    @Published var isApplying: Bool = false
    @Published var applyingLayoutID: UUID? = nil
    @Published var lastApplyStatus: String? = nil

    private var applyTask: Task<Void, Never>?
    private var applyRunID: UUID?

    private init() {}

    func cancelApply() {
        applyTask?.cancel()
        applyTask = nil
        applyRunID = nil
        isApplying = false
        applyingLayoutID = nil
    }

    func captureCurrentLayout(name: String) -> WorkspaceLayout? {
        guard PermissionsManager.shared.hasAccessibility else {
            lastApplyStatus = L10n.t(
                "Bedienungshilfen erforderlich, um Fenster-Layouts zu erfassen.",
                "Accessibility permission is required to capture window layouts."
            )
            return nil
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        let settings = AppSettings.shared.payload.snapping
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var slots: [WorkspaceWindowSlot] = []

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  !app.isTerminated,
                  app.processIdentifier != selfPID,
                  !app.isHidden,
                  let bundleID = app.bundleIdentifier else {
                continue
            }

            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let axWindows = windowsRef as? [AXUIElement] else {
                continue
            }

            for axWin in axWindows {
                guard isStandardVisibleWindow(axWin) else { continue }
                guard let frame = WindowSnapManager.shared.axFrame(of: axWin),
                      frame.width >= 60, frame.height >= 40 else {
                    continue
                }

                let screen = WindowSnapManager.shared.screen(forAXRect: frame) ?? screens[0]
                let displayIdx = screens.firstIndex(of: screen) ?? 0
                let vis = WindowSnapManager.shared.usableAXVisibleFrame(for: screen, settings: settings)
                guard vis.width > 0, vis.height > 0 else { continue }

                let relX = max(0.0, min(1.0, (frame.minX - vis.minX) / vis.width))
                let relY = max(0.0, min(1.0, (frame.minY - vis.minY) / vis.height))
                let relW = max(0.05, min(1.0, frame.width / vis.width))
                let relH = max(0.05, min(1.0, frame.height / vis.height))

                let title = axString(axWin, kAXTitleAttribute) ?? ""
                let appName = app.localizedName ?? bundleID

                slots.append(WorkspaceWindowSlot(
                    bundleIdentifier: bundleID,
                    appName: appName,
                    titleHint: title,
                    displayIndex: displayIdx,
                    relX: relX,
                    relY: relY,
                    relW: relW,
                    relH: relH
                ))
            }
        }

        guard !slots.isEmpty else {
            lastApplyStatus = L10n.t(
                "Keine offenen Standardfenster zum Speichern gefunden.",
                "No open standard windows found to save."
            )
            return nil
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? L10n.t("Arbeitsbereich", "Workspace") : trimmed

        return WorkspaceLayout(
            name: finalName,
            windows: slots,
            shortcut: nil,
            launchMissingApps: true,
            createdAt: Date()
        )
    }

    func apply(_ layout: WorkspaceLayout) {
        cancelApply()

        guard PermissionsManager.shared.hasAccessibility else {
            lastApplyStatus = L10n.t(
                "Bedienungshilfen erforderlich, um Arbeitsbereich anzuwenden.",
                "Accessibility permission is required to apply workspace layout."
            )
            return
        }

        guard !layout.windows.isEmpty else {
            lastApplyStatus = L10n.t(
                "Dieser Arbeitsbereich enthält keine Fenster.",
                "This workspace layout has no saved windows."
            )
            return
        }

        let runID = UUID()
        applyRunID = runID
        isApplying = true
        applyingLayoutID = layout.id
        lastApplyStatus = nil

        applyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.applyRunID == runID {
                    self.isApplying = false
                    self.applyingLayoutID = nil
                    self.applyTask = nil
                    self.applyRunID = nil
                }
            }

            var allocatedWindowIDs = Set<CGWindowID>()
            var positionedCount = 0
            var pendingSlots: [WorkspaceWindowSlot] = []

            // Pass 1: Position already-running windows
            for slot in layout.windows {
                if Task.isCancelled { return }
                if self.positionSlotIfAvailable(slot, allocatedWindowIDs: &allocatedWindowIDs) {
                    positionedCount += 1
                } else {
                    pendingSlots.append(slot)
                }
            }

            // Pass 2: Optionally launch missing apps and poll up to 4 seconds
            if layout.launchMissingApps && !pendingSlots.isEmpty {
                let runningBundleIDs = Set(
                    NSWorkspace.shared.runningApplications
                        .filter { !$0.isTerminated }
                        .compactMap(\.bundleIdentifier)
                )
                let missingBundleIDs = Set(pendingSlots.map(\.bundleIdentifier)).subtracting(runningBundleIDs)
                var launchedAny = false

                for bundleID in missingBundleIDs {
                    if Task.isCancelled { return }
                    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                        let config = NSWorkspace.OpenConfiguration()
                        config.activates = false
                        if (try? await NSWorkspace.shared.openApplication(at: appURL, configuration: config)) != nil {
                            launchedAny = true
                        }
                    }
                }

                if launchedAny {
                    for _ in 0..<16 {
                        if Task.isCancelled || pendingSlots.isEmpty { break }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        if Task.isCancelled { return }

                        var remaining: [WorkspaceWindowSlot] = []
                        for slot in pendingSlots {
                            if self.positionSlotIfAvailable(slot, allocatedWindowIDs: &allocatedWindowIDs) {
                                positionedCount += 1
                            } else {
                                remaining.append(slot)
                            }
                        }
                        pendingSlots = remaining
                    }
                }
            }

            if !Task.isCancelled {
                self.lastApplyStatus = "\(L10n.t("Angewendet", "Applied")): \(layout.name) (\(positionedCount)/\(layout.windows.count))"
            }
        }
    }

    private func positionSlotIfAvailable(
        _ slot: WorkspaceWindowSlot,
        allocatedWindowIDs: inout Set<CGWindowID>
    ) -> Bool {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }

        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular &&
            !$0.isTerminated &&
            $0.bundleIdentifier?.caseInsensitiveCompare(slot.bundleIdentifier) == .orderedSame
        }
        guard !apps.isEmpty else { return false }

        struct Candidate {
            let app: NSRunningApplication
            let axWin: AXUIElement
            let wid: CGWindowID
            let title: String
        }

        var candidates: [Candidate] = []
        for app in apps {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let axWindows = windowsRef as? [AXUIElement] else {
                continue
            }
            for axWin in axWindows {
                guard isStandardEligibleForApply(axWin) else { continue }
                var wid: CGWindowID = 0
                _ = _CmdTabWorkspaceGetWindowID(axWin, &wid)
                if wid != 0 && allocatedWindowIDs.contains(wid) { continue }
                let title = axString(axWin, kAXTitleAttribute) ?? ""
                candidates.append(Candidate(app: app, axWin: axWin, wid: wid, title: title))
            }
        }

        guard !candidates.isEmpty else { return false }

        let hint = slot.titleHint.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched: Candidate? = {
            if !hint.isEmpty {
                if let exact = candidates.first(where: { $0.title == hint }) { return exact }
                if let contains = candidates.first(where: {
                    $0.title.localizedCaseInsensitiveContains(hint) || hint.localizedCaseInsensitiveContains($0.title)
                }) {
                    return contains
                }
            }
            return candidates.first
        }()

        guard let chosen = matched else { return false }
        if chosen.wid != 0 {
            allocatedWindowIDs.insert(chosen.wid)
        }

        if chosen.app.isHidden {
            chosen.app.unhide()
        }
        if axBool(chosen.axWin, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(chosen.axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        if axBool(chosen.axWin, "AXFullScreen") == true {
            AXUIElementSetAttributeValue(chosen.axWin, "AXFullScreen" as CFString, kCFBooleanFalse)
        }

        let targetScreen = screens[min(max(0, slot.displayIndex), screens.count - 1)]
        WindowSnapManager.shared.applyNormalizedFrame(
            relX: slot.relX,
            relY: slot.relY,
            relW: slot.relW,
            relH: slot.relH,
            on: targetScreen,
            to: chosen.axWin
        )
        AXUIElementPerformAction(chosen.axWin, kAXRaiseAction as CFString)
        return true
    }

    private func isStandardVisibleWindow(_ axWin: AXUIElement) -> Bool {
        if let role = axString(axWin, kAXRoleAttribute), role != kAXWindowRole as String {
            return false
        }
        if let subrole = axString(axWin, kAXSubroleAttribute), subrole != kAXStandardWindowSubrole as String {
            return false
        }
        if axBool(axWin, kAXMinimizedAttribute) == true { return false }
        if axBool(axWin, "AXFullScreen") == true { return false }
        return true
    }

    private func isStandardEligibleForApply(_ axWin: AXUIElement) -> Bool {
        if let role = axString(axWin, kAXRoleAttribute), role != kAXWindowRole as String {
            return false
        }
        if let subrole = axString(axWin, kAXSubroleAttribute), subrole != kAXStandardWindowSubrole as String {
            return false
        }
        return true
    }

    private func axString(_ element: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private func axBool(_ element: AXUIElement, _ attr: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success else { return nil }
        return (ref as? NSNumber)?.boolValue
    }
}
