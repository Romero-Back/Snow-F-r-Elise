import AppKit
import SpriteKit

final class DesktopDecor {
    let renderer = HolidayDecor(behindWindows: true)
    private let window: NSWindow
    private let view: LowResSKView

    init(frame: CGRect) {
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        view = LowResSKView(frame: CGRect(origin: .zero, size: frame.size))
        view.allowsTransparency = true
        view.ignoresSiblingOrder = true
        view.preferredFramesPerSecond = 24
        window.contentView = view
        window.setFrame(frame, display: false)
        view.presentScene(DesktopDecorScene(frame: frame, renderer: renderer))
    }

    func setVisible(_ visible: Bool) {
        view.isPaused = !visible
        if visible == window.isVisible { return }
        if visible { window.orderFrontRegardless() }
        else { window.orderOut(nil) }
    }

    func close() {
        setVisible(false)
        view.presentScene(nil)
    }
}

private final class DesktopDecorScene: SKScene {
    private let screenFrame: CGRect
    private let renderer: HolidayDecor
    private var nextPowerCheck: TimeInterval = 0

    init(frame: CGRect, renderer: HolidayDecor) {
        self.screenFrame = frame
        self.renderer = renderer
        super.init(size: frame.size)
        backgroundColor = .clear
        scaleMode = .resizeFill
        addChild(renderer.node)
    }

    required init?(coder: NSCoder) { nil }

    override func update(_ currentTime: TimeInterval) {
        if currentTime >= nextPowerCheck {
            nextPowerCheck = currentTime + 1
            let power = ProcessInfo.processInfo
            let limited = power.isLowPowerModeEnabled || [.serious, .critical].contains(power.thermalState)
            let fps = limited ? 12 : 24
            if view?.preferredFramesPerSecond != fps { view?.preferredFramesPerSecond = fps }
        }
        renderer.update(t: currentTime, screen: screenFrame, wins: [])
    }
}

/// A small window intercepts the press only while Control is held over a decoration.
final class DesktopDecorDrag: NSView {
    struct Target {
        let id: UUID
        let origin: CGPoint
        let frame: CGRect
    }

    private struct Drag {
        let target: Target
        let move: DesktopMove
        let detach: Bool
        var moved = false
    }

    var targetAt: ((CGPoint) -> Target?)?
    var didMove: (() -> Void)?
    var windows: (() -> [WinInfo])?
    private var drag: Drag?
    private let capture = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)

    init() {
        super.init(frame: .zero)
        capture.isOpaque = false
        capture.hasShadow = false
        capture.isReleasedWhenClosed = false
        // A small nonzero alpha makes the area respond to mouse events.
        capture.backgroundColor = NSColor(white: 0, alpha: 0.012)
        capture.level = .statusBar
        capture.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        capture.contentView = self
    }

    required init?(coder: NSCoder) { nil }

    func update() {
        if drag != nil {
            if NSEvent.pressedMouseButtons & 3 == 0 { endDrag(at: NSEvent.mouseLocation) }
            return
        }
        guard NSEvent.modifierFlags.contains(.control), let target = targetAt?(NSEvent.mouseLocation) else {
            hide()
            return
        }
        // Minimize the area that can intercept a departing cursor or Control-click.
        let point = NSEvent.mouseLocation
        let vicinity = CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)
        let frame = vicinity.intersection(target.frame)
        guard !frame.isNull, !frame.isEmpty else { hide(); return }
        if capture.frame != frame { capture.setFrame(frame, display: true) }
        if !capture.isVisible { capture.orderFrontRegardless() }
    }

    func stop() {
        finishMove()
        hide()
    }

    private func hide() {
        if capture.isVisible { capture.orderOut(nil) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) { beginDrag(with: event) }
    override func rightMouseDown(with event: NSEvent) { beginDrag(with: event) }
    override func mouseDragged(with event: NSEvent) { moveDrag(to: screenPoint(for: event)) }
    override func rightMouseDragged(with event: NSEvent) { moveDrag(to: screenPoint(for: event)) }
    override func mouseUp(with event: NSEvent) { endDrag(at: screenPoint(for: event)) }
    override func rightMouseUp(with event: NSEvent) { endDrag(at: screenPoint(for: event)) }

    private func screenPoint(for event: NSEvent) -> CGPoint {
        capture.convertPoint(toScreen: event.locationInWindow)
    }

    private func beginDrag(with event: NSEvent) {
        guard event.modifierFlags.contains(.control) else { return }
        let point = screenPoint(for: event)
        if let target = targetAt?(point) {
            drag = Drag(target: target, move: DesktopMove(origin: target.origin, start: point),
                        detach: event.modifierFlags.contains(.option))
        }
    }

    private func moveDrag(to point: CGPoint) {
        guard var drag, point != drag.move.start || drag.moved else { return }
        if DecorStore.shared.moveOnDesktop(drag.target.id, to: drag.move.destination(for: point),
                                          wins: windows?() ?? [], detach: drag.detach) {
            drag.moved = true
            self.drag = drag
        } else {
            stop()
        }
    }

    private func endDrag(at point: CGPoint) {
        moveDrag(to: point)
        finishMove()
        hide()
    }

    private func finishMove() {
        let moved = drag?.moved == true
        drag = nil
        if moved {
            DecorStore.shared.finishDesktopMove()
            didMove?()
        }
    }
}
