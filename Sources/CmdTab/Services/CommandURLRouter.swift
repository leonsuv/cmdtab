import AppKit
import Foundation

@MainActor
enum CommandURLRouter {
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "cmdtab" else { return false }
        guard let host = url.host?.lowercased() else { return false }

        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch host {
        case "switcher":
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let searchParam = comps?.queryItems?.first(where: { $0.name.lowercased() == "search" })?.value?.lowercased()
            let openSearch = (searchParam == "1" || searchParam == "true" || searchParam == "yes")
            SwitcherPanelController.shared.showManually(openSearch: openSearch)
            return true

        case "snap":
            guard !rawPath.isEmpty,
                  let action = SnapAction.allCases.first(where: {
                      $0 != .none && $0.rawValue.caseInsensitiveCompare(rawPath) == .orderedSame
                  }) else {
                return false
            }
            WindowSnapManager.shared.execute(action)
            return true

        case "workspace":
            guard !rawPath.isEmpty else { return false }
            let layouts = AppSettings.shared.payload.workspaceLayouts
            if let uuid = UUID(uuidString: rawPath),
               let byID = layouts.first(where: { $0.id == uuid }) {
                WorkspaceLayoutManager.shared.apply(byID)
                return true
            }
            if let byName = layouts.first(where: { $0.name.caseInsensitiveCompare(rawPath) == .orderedSame }) {
                WorkspaceLayoutManager.shared.apply(byName)
                return true
            }
            return false

        case "settings":
            if !rawPath.isEmpty,
               let section = SettingsSection.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(rawPath) == .orderedSame }) {
                SettingsUIState.shared.selectedSection = section
            }
            SettingsWindowController.shared.show()
            return true

        case "focus-only":
            guard PermissionsManager.shared.hasAccessibility,
                  let frontApp = NSWorkspace.shared.frontmostApplication else {
                return false
            }
            let selfPID = ProcessInfo.processInfo.processIdentifier
            if frontApp.isHidden {
                frontApp.unhide()
            }
            _ = frontApp.activate()
            for app in NSWorkspace.shared.runningApplications {
                guard app.activationPolicy == .regular,
                      !app.isTerminated,
                      app.processIdentifier != frontApp.processIdentifier,
                      app.processIdentifier != selfPID else {
                    continue
                }
                if !app.isHidden {
                    app.hide()
                }
            }
            return true

        default:
            return false
        }
    }

    static func workspaceURL(for layout: WorkspaceLayout) -> String {
        let encoded = layout.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? layout.id.uuidString
        return "cmdtab://workspace/\(encoded)"
    }
}
