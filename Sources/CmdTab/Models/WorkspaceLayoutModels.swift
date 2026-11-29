import Foundation

struct WorkspaceWindowSlot: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var bundleIdentifier: String
    var appName: String
    var titleHint: String
    var displayIndex: Int
    var relX: Double
    var relY: Double
    var relW: Double
    var relH: Double
}

struct WorkspaceLayout: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var windows: [WorkspaceWindowSlot]
    var shortcut: SnapKeyCombo? = nil
    var launchMissingApps: Bool = true
    var createdAt: Date = Date()
}
