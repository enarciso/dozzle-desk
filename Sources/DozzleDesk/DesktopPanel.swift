import AppKit
import Combine
import DozzleCore
import SwiftUI

/// Borderless, transparent, non-activating panel pinned just above the desktop icons:
/// below every normal window, on every Space, never in ⌘-Tab or Mission Control cycling.
final class DesktopPanel: NSPanel {
    private static let autosaveName = "DozzleDeskPanel"
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var hostView: FirstMouseHostingView<DashboardView>?
    private var modelObserver: AnyCancellable?
    private var screenObserver: NSObjectProtocol?

    init(model: DeskModel, opacity: Double) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 160),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = true
        alphaValue = opacity
        animationBehavior = .none

        let host = FirstMouseHostingView(rootView: DashboardView(model: model))
        host.sizingOptions = [.intrinsicContentSize] // report size; don't constrain the window
        contentView = host
        hostView = host

        // After every model change, size the panel to the SwiftUI content's ideal size.
        modelObserver = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.fitToContent() } }
        }
        model.dragChanged = { [weak self] in self?.dragMoved() }
        model.dragEnded = { [weak self] in self?.dragFinished() }

        // Keep a saved position unless too little of it is left on any screen to reach.
        if !setFrameUsingName(Self.autosaveName) || !isReachable {
            resetPosition()
        }
        setFrameAutosaveName(Self.autosaveName)

        // A display unplugged or resized while the card is open can strand it the same way.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isReachable else { return }
                self.resetPosition()
            }
        }
    }

    override func close() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        super.close()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private var isReachable: Bool {
        CardPlacement.isReachable(frame, on: NSScreen.screens.map(\.visibleFrame))
    }

    private func fitToContent() {
        guard let hostView else { return }
        fit(hostView.intrinsicContentSize)
    }

    /// Resize to the SwiftUI content, keeping the top edge fixed.
    private func fit(_ size: CGSize) {
        let w = ceil(size.width), h = ceil(size.height)
        guard w > 0, h > 0, abs(frame.width - w) > 0.5 || abs(frame.height - h) > 0.5 else { return }
        var f = frame
        let top = f.maxY
        f.size = NSSize(width: w, height: h)
        f.origin.y = top - h
        setFrame(f, display: true)
    }

    /// Moves the card to the upper-left of the main screen, below the menu bar, and saves that
    /// as its position. PulseDesk uses the upper-right, so the two cards don't overlap.
    func resetPosition() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        setFrameTopLeftPoint(CardPlacement.defaultTopLeft(in: screen.visibleFrame))
        saveFrame(usingName: Self.autosaveName)
    }

    // Manual dragging (a non-key, non-activating panel can't rely on title-bar dragging).
    private func dragMoved() {
        let mouse = NSEvent.mouseLocation
        if dragStartMouse == nil {
            dragStartMouse = mouse
            dragStartOrigin = frame.origin
        }
        guard let m0 = dragStartMouse, let o0 = dragStartOrigin else { return }
        setFrameOrigin(NSPoint(x: o0.x + mouse.x - m0.x, y: o0.y + mouse.y - m0.y))
    }

    private func dragFinished() {
        dragStartMouse = nil
        dragStartOrigin = nil
        saveFrame(usingName: Self.autosaveName)
    }
}

/// Lets the first click on a background (non-key) panel land on the button under it.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    required init(rootView: Content) { super.init(rootView: rootView) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
