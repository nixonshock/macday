import SwiftUI

/// A named snapshot of everything that decides *what is on screen*: the sidebar
/// choice, the calendar scale, the three toolbar filters and the hidden calendars.
///
/// The search text is deliberately excluded — a preset that silently filters a
/// search would look like missing data.
struct ViewPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var selectionID: String
    var scale: String
    var showReminders: Bool
    var showCalendars: Bool
    var flaggedOnly: Bool
    var hiddenCalendarIDs: [String]

}

/// The toolbar dropdown: create, overwrite, recall, delete.
struct PresetsMenu: View {
    @EnvironmentObject var store: PlannerStore
    @State private var showingNewPreset = false
    @State private var newPresetName = ""

    var body: some View {
        Menu {
            Button("New Preset\u{2026}") {
                newPresetName = ""
                showingNewPreset = true
            }
            Button("Save Preset") { store.updateActivePreset() }
                .disabled(store.activePresetID == nil)
                .help(store.activePresetID == nil
                      ? "Select a preset first"
                      : "Overwrite the selected preset with what is on screen now")

            if !store.presets.isEmpty {
                Divider()
                ForEach(store.presets) { preset in
                    Button {
                        store.applyPreset(preset)
                    } label: {
                        if preset.id == store.activePresetID {
                            Label("\(preset.name) — \(store.summary(for: preset))", systemImage: "checkmark")
                        } else {
                            Text("\(preset.name) — \(store.summary(for: preset))")
                        }
                    }
                }
                Divider()
                Menu("Delete Preset") {
                    ForEach(store.presets) { preset in
                        Button(preset.name, role: .destructive) { store.requestDeletePreset(preset) }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.stack")
                    .font(.system(size: 12, weight: .medium))
                Text("Presets")
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Save and recall views — list, calendar scale and filters")
        .alert("New Preset", isPresented: $showingNewPreset) {
            TextField("Name", text: $newPresetName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { store.createPreset(named: newPresetName) }
        } message: {
            Text("Saves the current list, calendar scale and filters.")
        }
    }
}

/// Where a dragged preset would land: the row under the pointer, and whether it
/// goes above or below that row's midpoint. Drives the insertion line.
struct PresetDropTarget: Equatable {
    let id: UUID
    let above: Bool
}

/// Sidebar rows use this instead of `.dropDestination`, because it gets the
/// pointer's position inside the row — which is what lets the user see a line
/// where the preset will land.
struct PresetRowDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var drop: PresetDropTarget?
    @Binding var dragging: UUID?
    let store: PlannerStore

    func dropEntered(info: DropInfo) { update(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if drop?.id == targetID { drop = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { drop = nil; dragging = nil }
        guard let moving = dragging, moving != targetID,
              let target = drop, target.id == targetID,
              let targetIndex = store.presets.firstIndex(where: { $0.id == targetID })
        else { return false }
        store.movePreset(moving, toIndex: target.above ? targetIndex : targetIndex + 1)
        return true
    }

    private func update(_ info: DropInfo) {
        // Rows are ~24 pt tall; the midpoint decides above vs below.
        let next = PresetDropTarget(id: targetID, above: info.location.y < 13)
        if drop != next { drop = next }
    }
}
