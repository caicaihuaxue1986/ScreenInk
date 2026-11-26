import AppKit

final class OverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        setFrame(screen.frame, display: true)
    }
}

final class OverlayController {
    let screen: NSScreen
    let window: OverlayWindow
    let canvas: CanvasView
    weak var delegate: CanvasDelegate? {
        didSet { canvas.delegate = delegate }
    }

    init(screen: NSScreen) {
        self.screen = screen
        self.window = OverlayWindow(screen: screen)
        self.canvas = CanvasView(frame: screen.frame)
        self.canvas.autoresizingMask = [.width, .height]
        self.window.contentView = canvas
    }

    var frame: CGRect { screen.frame }

    func show(ghost: Bool) {
        window.setFrame(screen.frame, display: true)
        canvas.frame = CGRect(origin: .zero, size: screen.frame.size)
        window.ignoresMouseEvents = ghost
        window.orderFrontRegardless()
    }

    func hide() {
        canvas.stopAnimations()
        window.orderOut(nil)
    }

    func makeKey() {
        guard !window.ignoresMouseEvents else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }
}
