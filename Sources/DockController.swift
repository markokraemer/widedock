import AppKit
import Combine
import SwiftUI

private let dockLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))

final class DockPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = dockLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = false
        worksWhenModal = true
    }

    // Never steal keyboard focus from the app you're working in.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Clicks land on the first try even though the panel is never key.
final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class DockController {
    private let model: DockModel
    private let settings = Settings.shared
    private let panel = DockPanel()
    private let label = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let labelHost = NSHostingView(rootView: LabelView(text: "", size: 13))
    private var screen: NSScreen
    private var shown = true
    private var lastInside = Date()
    private var menuOpen = false
    private var cancellables = Set<AnyCancellable>()
    private var mouseTimer: Timer?

    init(model: DockModel) {
        self.model = model
        screen = NSScreen.main ?? NSScreen.screens[0]

        let host = ClickThroughHostingView(rootView: DockView(model: model))
        host.sizingOptions = []
        panel.contentView = host

        label.isOpaque = false
        label.backgroundColor = .clear
        label.hasShadow = false
        label.ignoresMouseEvents = true
        label.level = NSWindow.Level(rawValue: dockLevel.rawValue + 1)
        label.collectionBehavior = panel.collectionBehavior
        labelHost.sizingOptions = []
        label.contentView = labelHost

        model.$items.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.relayout() }
        }.store(in: &cancellables)
        settings.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.model.rebuild()
                self?.relayout()
            }
        }.store(in: &cancellables)
        model.$hoveredID.removeDuplicates().sink { [weak self] id in
            DispatchQueue.main.async { self?.updateLabel(id) }
        }.store(in: &cancellables)

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !NSScreen.screens.contains(self.screen) { self.screen = NSScreen.main ?? NSScreen.screens[0] }
                self.relayout()
            }
        }
        nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpen = true }
        }
        nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.menuOpen = false
                self?.lastInside = Date()
            }
        }

        shown = !settings.autohide
        relayout()
        panel.orderFrontRegardless()

        mouseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: Geometry

    private func shownFrame() -> NSRect {
        let l = model.layout, f = screen.frame
        return NSRect(x: (f.midX - l.barWidth / 2).rounded(), y: f.minY + settings.bottomGap,
                      width: l.barWidth, height: l.barHeight)
    }

    private func hiddenFrame() -> NSRect {
        var r = shownFrame()
        r.origin.y = screen.frame.minY - r.height - 2
        return r
    }

    func relayout() {
        let layout = model.computeLayout(width: screen.frame.width - 2 * settings.sideMargin)
        if layout != model.layout { model.layout = layout }
        panel.setFrame(shown ? shownFrame() : hiddenFrame(), display: true)
    }

    // MARK: Autohide + hover

    private func tick() {
        let m = NSEvent.mouseLocation
        let mouseScreen = NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) }
        let atEdge = mouseScreen.map { m.y <= $0.frame.minY + 1.5 } ?? false

        if !settings.autohide {
            if !shown { setShown(true) }
        } else if !shown {
            if atEdge, let s = mouseScreen {
                if s != screen {
                    screen = s
                    relayout()
                }
                setShown(true)
            }
        } else {
            let hot = panel.frame.insetBy(dx: -2, dy: -2)
            if NSMouseInRect(m, hot, false) || menuOpen || model.dropTargetID != nil || (atEdge && mouseScreen == screen) {
                lastInside = Date()
            } else if Date().timeIntervalSince(lastInside) > 0.35 {
                setShown(false)
            }
        }

        var hovered: String?
        if shown, !menuOpen, NSMouseInRect(m, panel.frame, false) {
            hovered = model.item(atBarX: m.x - panel.frame.minX)?.id
        }
        if hovered != model.hoveredID { model.hoveredID = hovered }
    }

    private func setShown(_ show: Bool) {
        guard show != shown else { return }
        shown = show
        lastInside = Date()
        if !show { model.hoveredID = nil }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = show ? 0.18 : 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
            panel.animator().setFrame(show ? shownFrame() : hiddenFrame(), display: true)
        }
    }

    private func updateLabel(_ id: String?) {
        guard settings.showLabels, let id, let item = model.items.first(where: { $0.id == id }),
              let center = model.layout.centers[id] else {
            label.orderOut(nil)
            return
        }
        let fontSize = min(18, max(12, model.layout.icon * 0.15))
        labelHost.rootView = LabelView(text: item.name, size: fontSize)
        let size = labelHost.fittingSize
        let f = screen.frame
        var x = panel.frame.minX + center - size.width / 2
        x = min(max(x, f.minX + 4), f.maxX - size.width - 4)
        let y = shownFrame().maxY + model.layout.icon * (settings.hoverScale - 1) + 6
        label.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        label.orderFrontRegardless()
    }
}
