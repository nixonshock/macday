import AppKit
import SwiftUI
import Combine

/// Owns the menu-bar item.
///
/// Deliberately AppKit rather than SwiftUI's `MenuBarExtra`: a Scene cannot be
/// added or removed at runtime, so a "show in the menu bar" switch would need a
/// relaunch to take effect. `NSStatusItem` installs and removes immediately.
final class StatusBarController: NSObject, ObservableObject, NSPopoverDelegate {
    static let shared = StatusBarController()

    private var item: NSStatusItem?
    private var popover = NSPopover()
    private var ticker: Timer?
    private weak var store: PlannerStore?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var storeObserver: AnyCancellable?

    private var enabled: Bool { UserDefaults.standard.object(forKey: "menuBarEnabled") as? Bool ?? true }
    private var showsTitle: Bool { UserDefaults.standard.object(forKey: "menuBarShowsTitle") as? Bool ?? true }
    private var showsTime: Bool { UserDefaults.standard.object(forKey: "menuBarShowsTime") as? Bool ?? true }
    /// Long titles can slide through the item instead of being cut at `maxLength`.
    private var scrollsTitle: Bool { UserDefaults.standard.object(forKey: "menuBarScrollsTitle") as? Bool ?? true }

    private var scrollTimer: Timer?
    private var scrollOffset = 0
    private var scrollTitle = ""
    private var scrollPrefix = "  "


    /// Menu bar real estate is shared, so titles are clipped to a length the
    /// user picks. 6…60 keeps it from becoming either a dot or a wall of text.
    private var maxLength: Int {
        let stored = UserDefaults.standard.object(forKey: "menuBarMaxLength") as? Int ?? 20
        return min(max(stored, 6), 60)
    }

    func start(with store: PlannerStore) {
        self.store = store
        popover.behavior = .transient
        popover.delegate = self
        popover.animates = false
        popover.contentSize = NSSize(width: 330, height: 250)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPanel().environmentObject(store)
        )
        NotificationCenter.default.addObserver(forName: .macDayCloseMenuPanel, object: nil, queue: .main) { [weak self] _ in
            self?.popover.performClose(nil)
        }
        // EventKit loads asynchronously after launch, so a single refresh here
        // would draw an empty item and leave it empty until the next tick. Follow
        // the store instead, and tick the clock as a backstop.
        storeObserver = store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refreshTitle() }
            }

        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.refreshTitle()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        refresh()

        // First paint is usually before the first fetch returns.
        for delay in [1.5, 4.0, 9.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.refreshTitle()
            }
        }
    }

    /// Re-reads the settings: installs or removes the item, then updates its text.
    func refresh() {
        if enabled {
            installIfNeeded()
        } else {
            remove()
        }
        refreshTitle()
    }

    private func installIfNeeded() {
        guard item == nil else { return }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "MacDay")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setButtonType(.momentaryChange)
        }
        item = status
    }

    private func remove() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        popover.performClose(nil)
    }

    private func refreshTitle() {
        guard let button = item?.button, let store else { return }
        let focus = store.menuBarFocus()
        button.image = NSImage(systemSymbolName: focus?.icon ?? "checklist",
                               accessibilityDescription: "MacDay")
        button.image?.isTemplate = true
        if showsTitle, let focus {
            let prefix = (showsTime && !focus.detail.isEmpty) ? "  \(focus.detail) " : "  "
            if scrollsTitle, focus.title.count > maxLength {
                startScrolling(title: focus.title, prefix: prefix)
            } else {
                stopScrolling()
                button.title = prefix + clipped(focus.title)
            }
        } else {
            stopScrolling()
            button.title = ""
        }
        button.toolTip = focus.map { $0.detail.isEmpty ? $0.title : "\($0.detail) \($0.title)" }
    }

    // MARK: - Scrolling title

    private func clipped(_ title: String) -> String {
        let limit = maxLength
        guard title.count > limit else { return title }
        return String(title.prefix(max(limit - 1, 1))) + "…"
    }

    /// Slides the whole title through the item, wrapping around. The window is
    /// exactly `maxLength` characters, so the item never resizes — a growing and
    /// shrinking menu bar item is far more distracting than the movement itself.
    private func startScrolling(title: String, prefix: String) {
        scrollTitle = title
        scrollPrefix = prefix
        if scrollTimer == nil {
            let timer = Timer(timeInterval: 0.32, repeats: true) { [weak self] _ in
                self?.scrollTick()
            }
            RunLoop.main.add(timer, forMode: .common)
            scrollTimer = timer
        }
        scrollTick()
    }

    private func scrollTick() {
        guard let button = item?.button else { stopScrolling(); return }
        let limit = maxLength
        // A gap and a dot separate the end from the beginning once it wraps.
        let tape = Array(scrollTitle + "   ·   ")
        guard tape.count > limit else {
            stopScrolling()
            button.title = scrollPrefix + scrollTitle
            return
        }
        let start = scrollOffset % tape.count
        var window = ""
        window.reserveCapacity(limit)
        for index in 0..<limit {
            window.append(tape[(start + index) % tape.count])
        }
        button.title = scrollPrefix + window
        scrollOffset = (start + 1) % tape.count
    }

    private func stopScrolling() {
        scrollOffset = 0
        if let scrollTimer {
            scrollTimer.invalidate()
            self.scrollTimer = nil
        }
    }

    // MARK: - Outside clicks

    func popoverDidShow(_ notification: Notification) {
        installClickMonitors()
    }

    func popoverDidClose(_ notification: Notification) {
        removeClickMonitors()
    }

    private func installClickMonitors() {
        removeClickMonitors()
        // Clicks inside this app (the main window, the status button) never reach a
        // global monitor, so a local one closes the panel for those.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            let inPopover = event.window === self.popover.contentViewController?.view.window
            let inStatusItem = event.window === self.item?.button?.window
            if !inPopover && !inStatusItem {
                self.popover.performClose(nil)
            }
            return event
        }
        // Clicks anywhere else on screen (other apps, desktop) only arrive here.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }

    private func removeClickMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
    }

    deinit {
        removeClickMonitors()
    }

    @objc private func togglePopover() {
        guard let button = item?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        refreshTitle()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }
}
