import AppKit
import DozzleCore
import SwiftUI

/// Menu bar item. Left-click: Control Center-style dropdown dashboard.
/// Right-click (or Control-click): the classic menu.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: DeskModel
    private let popover = NSPopover()
    private let menu = NSMenu()
    private let headerItem = NSMenuItem(title: "Connecting…", action: nil, keyEquivalent: "")
    private let showCardItem = NSMenuItem(title: "Show Desktop Card", action: nil, keyEquivalent: "")
    private let clickThroughItem = NSMenuItem(title: "Click-through", action: nil, keyEquivalent: "")
    private let opacityItem = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
    private let showNetworkItem = NSMenuItem(title: "Show Network", action: nil, keyEquivalent: "")
    private let showLogsItem = NSMenuItem(title: "Show Logs", action: nil, keyEquivalent: "")
    private let logLevelItem = NSMenuItem(title: "Log Level", action: nil, keyEquivalent: "")
    private var logLevelItems: [NSMenuItem] = []
    /// Called when the dropdown opens (true) or closes (false).
    var onPopoverShown: ((Bool) -> Void)?
    private lazy var resetItem = makeItem("Reset Position", shortcut: "") { $0.resetPosition() }
    private var opacityItems: [NSMenuItem] = []
    private var lastHeader = ""
    private var lastTint: NSColor?

    init(model: DeskModel) {
        self.model = model
        super.init()

        if let button = item.button {
            let img = NSImage(systemSymbolName: "server.rack", accessibilityDescription: "DozzleDesk")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover.behavior = .transient          // closes when you click anywhere else
        popover.animates = true
        popover.appearance = NSAppearance(named: .vibrantDark)
        popover.delegate = self

        buildMenu()
    }

    func setEndpoint(_ endpoint: String) {
        item.button?.toolTip = "DozzleDesk — \(endpoint)\nClick for dashboard, right-click for menu"
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closePopover()
            item.menu = menu
            sender.performClick(nil)   // shows the menu
            item.menu = nil            // so the next left-click reaches us again
        } else if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard !popover.isShown else { return }
        guard let button = item.button else { return }
        // Built fresh each time and released on close, so nothing renders while it's hidden.
        let controller = NSHostingController(rootView: DashboardView(model: model, style: .popover))
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        onPopoverShown?(true)
    }

    func closePopover() {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        onPopoverShown?(false)
    }

    // MARK: Right-click menu

    private func buildMenu() {
        menu.delegate = self
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())
        menu.addItem(makeItem("Open Dozzle", shortcut: "o") { $0.openDozzle() })
        menu.addItem(makeItem("Reconnect Now", shortcut: "r") { $0.reconnect() })
        menu.addItem(makeItem("Change Dozzle URL…", shortcut: ",") { $0.changeURL() })
        menu.addItem(.separator())
        menu.autoenablesItems = false
        showCardItem.target = self
        showCardItem.action = #selector(toggleShowCard)
        menu.addItem(showCardItem)
        clickThroughItem.target = self
        clickThroughItem.action = #selector(toggleClickThrough)
        menu.addItem(clickThroughItem)

        let opacityMenu = NSMenu()
        for value in [1.0, 0.85, 0.7, 0.5] {
            let mi = NSMenuItem(title: "\(Int(value * 100))%", action: #selector(pickOpacity(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = value
            opacityMenu.addItem(mi)
            opacityItems.append(mi)
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)
        menu.addItem(resetItem)
        menu.addItem(.separator())
        showNetworkItem.target = self
        showNetworkItem.action = #selector(toggleShowNetwork)
        menu.addItem(showNetworkItem)
        showLogsItem.target = self
        showLogsItem.action = #selector(toggleShowLogs)
        menu.addItem(showLogsItem)
        let levelMenu = NSMenu()
        for level in LogLevel.allCases {
            let mi = NSMenuItem(title: level.title, action: #selector(pickLogLevel(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = level.rawValue
            levelMenu.addItem(mi)
            logLevelItems.append(mi)
        }
        logLevelItem.submenu = levelMenu
        menu.addItem(logLevelItem)
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit DozzleDesk", shortcut: "q") { $0.quit() })
    }

    private final class ActionBox: NSObject {
        let run: (DeskActions) -> Void
        init(_ run: @escaping (DeskActions) -> Void) { self.run = run }
    }

    private func makeItem(_ title: String, shortcut: String, _ run: @escaping (DeskActions) -> Void) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: #selector(runAction(_:)), keyEquivalent: shortcut)
        mi.target = self
        mi.representedObject = ActionBox(run)
        return mi
    }

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? ActionBox, let actions = model.actions else { return }
        box.run(actions)
    }

    @objc private func toggleShowCard() {
        model.actions?.setShowCard(!model.showCard)
    }

    @objc private func toggleShowNetwork() {
        model.actions?.setShowNetwork(!model.showNetwork)
    }

    @objc private func toggleShowLogs() {
        model.actions?.setShowLogs(!model.showLogs)
    }

    @objc private func pickLogLevel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let level = LogLevel(rawValue: raw) else { return }
        model.actions?.setLogLevel(level)
    }

    @objc private func toggleClickThrough() {
        model.actions?.setClickThrough(!model.clickThrough)
    }

    @objc private func pickOpacity(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        model.actions?.setOpacity(v)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        showCardItem.state = model.showCard ? .on : .off
        // Card-only options do nothing in dropdown-only mode.
        for mi in [clickThroughItem, opacityItem, resetItem] { mi.isEnabled = model.showCard }
        clickThroughItem.state = model.clickThrough ? .on : .off
        showNetworkItem.state = model.showNetwork ? .on : .off
        showLogsItem.state = model.showLogs ? .on : .off
        logLevelItem.isEnabled = model.showLogs
        for mi in logLevelItems {
            mi.state = (mi.representedObject as? String) == model.logLevel.rawValue ? .on : .off
        }
        for mi in opacityItems {
            mi.state = abs((mi.representedObject as? Double ?? 0) - model.opacity) < 0.01 ? .on : .off
        }
    }

    // MARK: Status

    func update(_ status: LinkStatus) {
        let problems = status.snapshot?.problems.count ?? 0
        let header: String
        let tint: NSColor?
        switch status.phase {
        case .live:
            let n = status.snapshot?.counts.total ?? 0
            header = "Live · \(n) containers · \(problems == 0 ? "all good" : "\(problems) need attention")"
            tint = problems > 0 ? .systemOrange : nil
        case .preflight, .connecting:
            header = "Connecting to \(status.endpoint)…"
            tint = nil
        case .lost:
            header = "Connection lost · retrying"
            tint = .systemOrange
        case .sleeping:
            header = "Paused (sleep)"
            tint = nil
        case .exited:
            header = "Closing"
            tint = .systemRed
        }
        if header != lastHeader {
            headerItem.title = header
            lastHeader = header
        }
        if tint != lastTint {
            item.button?.contentTintColor = tint
            lastTint = tint
        }
        let title = status.phase.isLive && problems > 0 ? " \(problems)" : ""
        if item.button?.title != title { item.button?.title = title }
    }

    func remove() {
        closePopover()
        popover.contentViewController = nil
        NSStatusBar.system.removeStatusItem(item)
    }
}
