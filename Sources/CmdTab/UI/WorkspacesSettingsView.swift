import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WorkspacesUIState: ObservableObject {
    static let shared = WorkspacesUIState()

    @Published var newLayoutName: String = ""
    @Published var selectedLayoutID: UUID? = nil
    @Published var recordingLayoutID: UUID? = nil
    @Published var copiedLayoutID: UUID? = nil
    var monitor: Any?

    func copyWorkspaceURL(for layout: WorkspaceLayout) {
        let urlStr = CommandURLRouter.workspaceURL(for: layout)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlStr, forType: .string)
        copiedLayoutID = layout.id
        let targetID = layout.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            if self?.copiedLayoutID == targetID {
                self?.copiedLayoutID = nil
            }
        }
    }

    func startRecordingShortcut(for layoutID: UUID) {
        stopRecordingShortcut()
        recordingLayoutID = layoutID
        HotkeyManager.shared.isPausedForRecording = true

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape
                self.stopRecordingShortcut()
                return nil
            }
            let mods = ModifierFlags.from(nsFlags: event.modifierFlags)
            guard !mods.isEmpty else { return nil }
            let combo = SnapKeyCombo(modifiers: mods, keyCode: event.keyCode)

            // Clear conflicting snapping shortcuts
            for (actionKey, existing) in AppSettings.shared.payload.snapping.shortcuts where existing == combo {
                AppSettings.shared.payload.snapping.shortcuts.removeValue(forKey: actionKey)
            }
            // Clear conflicting shortcuts on other workspace layouts
            for i in AppSettings.shared.payload.workspaceLayouts.indices {
                if AppSettings.shared.payload.workspaceLayouts[i].id == layoutID {
                    AppSettings.shared.payload.workspaceLayouts[i].shortcut = combo
                } else if AppSettings.shared.payload.workspaceLayouts[i].shortcut == combo {
                    AppSettings.shared.payload.workspaceLayouts[i].shortcut = nil
                }
            }
            self.stopRecordingShortcut()
            return nil
        }
    }

    func stopRecordingShortcut() {
        recordingLayoutID = nil
        HotkeyManager.shared.isPausedForRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

struct WorkspacesSettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var manager = WorkspaceLayoutManager.shared
    @ObservedObject var ui = WorkspacesUIState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("Arbeitsbereiche", "Workspaces"))
                    .font(.system(size: 22, weight: .bold))
                Text(L10n.t(
                    "Speichere aktuelle Fenster-Anordnungen und stelle sie jederzeit per Kurzbefehl oder Menü wieder her.",
                    "Save your current multi-window arrangements and restore them anytime via shortcut or menu."
                ))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }

            // Capture bar
            HStack(spacing: 10) {
                TextField(
                    L10n.t("Name des Arbeitsbereichs (z. B. Coding, Fokus)…", "Workspace name (e.g. Coding, Focus)…"),
                    text: $ui.newLayoutName
                )
                .textFieldStyle(.roundedBorder)

                Button {
                    if let layout = manager.captureCurrentLayout(name: ui.newLayoutName) {
                        settings.payload.workspaceLayouts.append(layout)
                        ui.selectedLayoutID = layout.id
                        ui.newLayoutName = ""
                    }
                } label: {
                    Label(L10n.t("Aktuelles Layout speichern", "Save Current Layout"), systemImage: "plus.rectangle.on.folder")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
            .background(cardBackground)

            if let status = manager.lastApplyStatus {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(status)
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("✕") { manager.lastApplyStatus = nil }
                        .buttonStyle(.plain)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
            }

            if settings.payload.workspaceLayouts.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.3.group")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text(L10n.t("Noch keine Arbeitsbereiche gespeichert", "No workspaces saved yet"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(L10n.t(
                        "Ordne deine Fenster so an, wie du sie brauchst, und klicke oben auf „Aktuelles Layout speichern“.",
                        "Arrange your windows as desired and click \"Save Current Layout\" above."
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(32)
                .background(cardBackground)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    layoutListPane
                    if let layout = settings.payload.workspaceLayouts.first(where: { $0.id == ui.selectedLayoutID }) {
                        layoutDetailPane(layout: layout)
                    }
                }
            }
        }
        .onAppear {
            if ui.selectedLayoutID == nil {
                ui.selectedLayoutID = settings.payload.workspaceLayouts.first?.id
            }
        }
        .onChange(of: ui.selectedLayoutID) { _, _ in
            ui.stopRecordingShortcut()
        }
        .onDisappear {
            ui.stopRecordingShortcut()
        }
    }

    private var layoutListPane: some View {
        VStack(spacing: 6) {
            ForEach(settings.payload.workspaceLayouts) { layout in
                let isSel = layout.id == ui.selectedLayoutID
                Button {
                    ui.stopRecordingShortcut()
                    ui.selectedLayoutID = layout.id
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(layout.name)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text("\(layout.windows.count) \(L10n.t("Fenster", "windows"))")
                                    .font(.system(size: 10))
                                if let sc = layout.shortcut {
                                    Text(sc.displayLabel)
                                        .font(.system(size: 10, design: .monospaced))
                                }
                            }
                            .foregroundStyle(isSel ? .white.opacity(0.85) : .secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSel ? Color.accentColor : Color.primary.opacity(0.05))
                    )
                    .foregroundStyle(isSel ? .white : .primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 205)
        .padding(10)
        .background(cardBackground)
    }

    private func layoutDetailPane(layout: WorkspaceLayout) -> some View {
        let layoutID = layout.id
        let safeBinding = Binding<WorkspaceLayout>(
            get: {
                settings.payload.workspaceLayouts.first(where: { $0.id == layoutID }) ?? layout
            },
            set: { updated in
                if let i = settings.payload.workspaceLayouts.firstIndex(where: { $0.id == layoutID }) {
                    settings.payload.workspaceLayouts[i] = updated
                }
            }
        )

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                TextField(L10n.t("Name", "Name"), text: safeBinding.name)
                    .textFieldStyle(.roundedBorder)

                if manager.isApplying && manager.applyingLayoutID == layoutID {
                    Button(L10n.t("Abbrechen", "Cancel")) {
                        manager.cancelApply()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        manager.apply(safeBinding.wrappedValue)
                    } label: {
                        Label(L10n.t("Anwenden", "Apply"), systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Divider()

            HStack {
                Text(L10n.t("Tastenkürzel", "Shortcut"))
                    .font(.system(size: 13))
                Spacer()
                shortcutRecorder(for: safeBinding)
            }

            Toggle(L10n.t("Fehlende Apps beim Anwenden starten", "Launch missing apps when applying"), isOn: safeBinding.launchMissingApps)

            Divider()

            Text("\(L10n.t("Gespeicherte Fenster", "Saved Windows")) (\(safeBinding.wrappedValue.windows.count))")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(safeBinding.wrappedValue.windows) { slot in
                        HStack(spacing: 8) {
                            Image(nsImage: appIcon(for: slot.bundleIdentifier))
                                .resizable()
                                .frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(slot.appName)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                if !slot.titleHint.isEmpty {
                                    Text(slot.titleHint)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text("Display \(slot.displayIndex + 1)")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)))
                    }
                }
            }
            .frame(maxHeight: 200)

            HStack(spacing: 10) {
                Button(L10n.t("Aus aktuellem Layout aktualisieren", "Update from Current")) {
                    if let refreshed = manager.captureCurrentLayout(name: safeBinding.wrappedValue.name) {
                        var updated = refreshed
                        updated.id = layoutID
                        updated.shortcut = safeBinding.wrappedValue.shortcut
                        updated.launchMissingApps = safeBinding.wrappedValue.launchMissingApps
                        safeBinding.wrappedValue = updated
                    }
                }

                Button {
                    ui.copyWorkspaceURL(for: safeBinding.wrappedValue)
                } label: {
                    Label(
                        ui.copiedLayoutID == layoutID
                            ? L10n.t("Kopiert!", "Copied!")
                            : L10n.t("Link kopieren", "Copy URL"),
                        systemImage: ui.copiedLayoutID == layoutID ? "checkmark" : "link"
                    )
                }

                Spacer()

                Button(L10n.t("Löschen", "Delete"), role: .destructive) {
                    ui.stopRecordingShortcut()
                    settings.payload.workspaceLayouts.removeAll { $0.id == layoutID }
                    ui.selectedLayoutID = settings.payload.workspaceLayouts.first?.id
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func shortcutRecorder(for binding: Binding<WorkspaceLayout>) -> some View {
        let layoutID = binding.wrappedValue.id
        let isRec = ui.recordingLayoutID == layoutID
        let combo = binding.wrappedValue.shortcut

        return HStack(spacing: 0) {
            Button {
                if isRec {
                    ui.stopRecordingShortcut()
                } else {
                    ui.startRecordingShortcut(for: layoutID)
                }
            } label: {
                Text(isRec
                     ? L10n.t("Drücken…", "Press…")
                     : (combo?.displayLabel ?? L10n.t("Kurzbefehl aufnehmen", "Record Shortcut")))
                    .font(.system(size: 11, weight: combo != nil || isRec ? .semibold : .regular))
                    .foregroundStyle(isRec ? Color.accentColor : (combo != nil ? .primary : .secondary))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if combo != nil {
                Divider().frame(height: 14)
                Button {
                    binding.shortcut.wrappedValue = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 155, height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isRec ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isRec ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private func appIcon(for bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.04))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
