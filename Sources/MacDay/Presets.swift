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

/// Where a dragged view would land: the row under the pointer, and whether it
/// goes above or below that row's midpoint. Drives the insertion line.
struct PresetDropTarget: Equatable {
    let id: UUID
    let above: Bool
}

/// Sidebar rows use this instead of `.dropDestination`, because it reads the
/// pointer's position inside the row — which is what draws the line showing
/// where the view will land.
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

/// Where a dragged list would land: the row under the pointer, and whether it goes
/// above or below that row's midpoint. Mirrors the view reorder, with String ids
/// because a list is keyed by its EventKit identifier.
struct ListDropTarget: Equatable {
    let id: String
    let above: Bool
}

struct ListRowDropDelegate: DropDelegate {
    let targetID: String
    @Binding var drop: ListDropTarget?
    @Binding var dragging: String?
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
              let targetIndex = store.lists.firstIndex(where: { $0.id == targetID })
        else { return false }
        store.moveList(moving, toIndex: target.above ? targetIndex : targetIndex + 1)
        return true
    }

    private func update(_ info: DropInfo) {
        let next = ListDropTarget(id: targetID, above: info.location.y < 13)
        if drop != next { drop = next }
    }
}
