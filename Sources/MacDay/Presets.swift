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
                        Button(preset.name, role: .destructive) { store.deletePreset(preset.id) }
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
