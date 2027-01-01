import SwiftUI

#if !PANEL_TEST
@main
struct AgentSweep {
    @MainActor static func main() {
        let app = NSApplication.shared
        #if APP_UPDATES
        if CommandLine.arguments.contains("--check-updater") { AppUpdates.verifyPackaging() }
        #endif
        let controller = StatusController(model: SweepModel())
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
    }
}
#endif

@MainActor
final class StatusController: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model: SweepModel
    private let popover = NSPopover()
    private var fallback: NSPanel?
    private(set) var item: NSStatusItem!
    #if APP_UPDATES
    private var updates: AppUpdates?
    #endif
    private var timer: Timer?
    private var pickingFolder = false

    init(model: SweepModel) { self.model = model }

    var visibleWindow: NSWindow? {
        if popover.isShown { return popover.contentViewController?.view.window }
        return fallback?.isVisible == true ? fallback : nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if APP_UPDATES
        updates = AppUpdates()
        model.checkForUpdates = { [weak self] in
            self?.dismiss()
            self?.updates?.checkForUpdates()
        }
        #endif
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "AgentSweepIndicator"
        guard let button = item.button else { return }
        button.image = Artwork.image(size: 19, template: true)
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("AgentSweep")
        model.updateIcon = { [weak self] in self?.updateStatus() }
        model.development.chooseFolder = { [weak self] title in try self?.chooseFolder(title) }
        updateStatus()
        popover.behavior = .transient
        popover.delegate = self
        if model.inventory == nil { model.refresh() }
        model.development.scanIfDue(minutes: model.intervalMinutes)
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.model.scanIfDue() }
        }
        timer?.tolerance = 10
        DispatchQueue.main.async { [weak self] in self?.show() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let moving: Bool
        if case .moving = model.screen { moving = true } else { moving = false }
        guard moving || model.development.executing else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Finish the current cleanup before quitting."
        alert.informativeText = "Wait for the cleanup to finish, then try again."
        alert.runModal()
        return .terminateCancel
    }

    private func updateStatus() {
        guard let button = item.button else { return }
        let size = sizeText(model.cacheTotal.bytes)
        let showSize = model.menuSize && model.inventory != nil
        item.length = showSize ? NSStatusItem.variableLength : NSStatusItem.squareLength
        button.imagePosition = showSize ? .imageLeading : .imageOnly
        button.title = showSize ? " " + size : ""
        button.toolTip = model.inventory == nil ? "AgentSweep" :
            "AgentSweep · \(size) in caches older than \(daysText(model.retention.days))"
    }

    @objc private func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            dismiss()
            guard let button = item.button else { return }
            let menu = NSMenu()
            let open = menu.addItem(withTitle: "Open AgentSweep", action: #selector(show), keyEquivalent: "")
            open.target = self
            menu.addItem(.separator())
            #if APP_UPDATES
            if let updates { menu.addItem(updates.menuItem()) }
            #endif
            menu.addItem(withTitle: "Quit AgentSweep", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
        } else if visibleWindow != nil {
            dismiss()
        } else {
            show()
        }
    }

    @objc private func show() {
        guard let button = item.button else { return }
        present(from: button)
    }

    func present(from button: NSView) {
        guard visibleWindow == nil, let screen = button.window?.screen ?? NSScreen.main else { return }
        let frame = screen.visibleFrame
        let height = min(600, max(360, frame.height - 22))
        let panel = Panel(model: model, height: height)
        NSApp.activate()
        if let anchor = button.window, anchor.frame.height > 0, anchor.frame.intersects(screen.frame) {
            popover.contentViewController = NSHostingController(rootView: panel)
            popover.contentSize = NSSize(width: Panel.width, height: height)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if popover.isShown {
                popover.contentViewController?.view.window?.makeKey()
                return
            }
        }

        // A crowded or hidden menu bar can leave a zero-height status button.
        // Keep the app accessible when the user opens it again in Finder.
        let rect = NSRect(x: frame.maxX - Panel.width - 12, y: frame.maxY - height - 8,
                          width: Panel.width, height: height)
        let window = NSPanel(contentRect: rect, styleMask: [.titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "AgentSweep"
        window.isMovable = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: panel)
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.setFrame(rect, display: false)
        window.delegate = self
        fallback = window
        window.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        if popover.isShown { popover.performClose(nil) }
        if let panel = fallback {
            fallback = nil
            panel.orderOut(nil)
            model.closePanel()
        }
    }

    private func chooseFolder(_ title: String) throws -> String? {
        pickingFolder = true
        popover.behavior = .applicationDefined
        defer {
            popover.behavior = .transient
            pickingFolder = false
            visibleWindow?.makeKey()
        }
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try DeveloperDisk().relative(url)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !pickingFolder else { return }
        if let window = notification.object as? NSWindow, window === fallback { dismiss() }
    }

    func popoverDidClose(_ notification: Notification) {
        model.closePanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
}
