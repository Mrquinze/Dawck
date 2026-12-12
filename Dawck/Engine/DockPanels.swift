import AppKit

/// The borderless window one dock lives in: on every Space, above normal
/// windows, click-through except over the dock itself.
final class DockPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // The plate draws its own shadow; a window shadow would outline the
        // whole window rectangle instead.
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The name bubble over the tile under the pointer, and the short toast for
/// errors and confirmations. A flat translucent plate rather than a blur: it
/// moves with the pointer, and a moving blur is the one thing that drops frames.
final class HoverLabel: NSPanel {
    static let label = HoverLabel(isToast: false)
    static let toast = HoverLabel(isToast: true)

    private let box = NSView()
    private let field = NSTextField(labelWithString: "")
    private let isToast: Bool
    private var hideWork: DispatchWorkItem?
    private var currentSize: CGSize = .zero
    private static var warmed = false

    private init(isToast: Bool) {
        self.isToast = isToast
        super.init(contentRect: NSRect(x: 0, y: 0, width: 80, height: 26),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        alphaValue = 0
        box.wantsLayer = true
        box.layer?.cornerCurve = .continuous
        box.layer?.borderWidth = 0.5
        field.font = .systemFont(ofSize: 12, weight: .medium)
        field.alignment = .center
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = isToast ? 3 : 1
        field.drawsBackground = false
        contentView = box
        box.addSubview(field)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Creating the window the first time costs tens of milliseconds; doing it
    /// once at launch keeps that out of the first hover.
    static func warmUp() {
        guard !warmed else { return }
        warmed = true
        for panel in [label, toast] {
            panel.field.stringValue = "Dawck"
            panel.setFrame(NSRect(x: -20_000, y: -20_000, width: 80, height: 26), display: true)
            panel.alphaValue = 0.01
            panel.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                panel.orderOut(nil)
                panel.alphaValue = 0
            }
        }
    }

    func show(_ text: String, near rect: NSRect, edge: DockEdge, dark: Bool, lifetime: TimeInterval? = nil) {
        hideWork?.cancel()
        box.layer?.backgroundColor = (dark ? NSColor(white: 0.12, alpha: 0.88) : NSColor(white: 0.98, alpha: 0.92)).cgColor
        box.layer?.borderColor = (dark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.1)).cgColor
        box.layer?.shadowOpacity = 0
        field.textColor = dark ? .white : .black
        field.stringValue = text
        let maxWidth: CGFloat = isToast ? 340 : 280
        field.preferredMaxLayoutWidth = maxWidth
        let natural = field.sizeThatFits(NSSize(width: maxWidth, height: 200))
        let size = NSSize(width: min(max(natural.width + 22, 36), maxWidth + 22), height: natural.height + (isToast ? 14 : 9))
        field.frame = NSRect(x: 11, y: (size.height - natural.height) / 2, width: size.width - 22, height: natural.height)
        if size != currentSize {
            currentSize = size
            setContentSize(size)
            box.layer?.cornerRadius = min(size.height / 2, 13)
        }
        var origin: NSPoint
        switch edge {
        case .bottom: origin = NSPoint(x: rect.midX - size.width / 2, y: rect.maxY + 8)
        case .top: origin = NSPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
        case .left: origin = NSPoint(x: rect.maxX + 10, y: rect.midY - size.height / 2)
        case .right: origin = NSPoint(x: rect.minX - size.width - 10, y: rect.midY - size.height / 2)
        }
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main {
            let bounds = screen.frame.insetBy(dx: 6, dy: 6)
            origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
            origin.y = min(max(origin.y, bounds.minY), bounds.maxY - size.height)
        }
        setFrameOrigin(origin)
        if !isVisible { orderFrontRegardless() }
        if alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                animator().alphaValue = 1
            }
        }
        if let lifetime {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + lifetime, execute: work)
        }
    }

    /// Hiding is instant and keeps the window where it is; ordering it out
    /// waits until it has been unused for a while.
    func hide() {
        hideWork?.cancel()
        guard isVisible else { return }
        alphaValue = 0
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.alphaValue < 0.01 else { return }
            self.orderOut(nil)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
}
