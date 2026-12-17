import AppKit
import BotCore

final class DockWindow: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0,y: 0,width: 56,height: 150),
                   styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isMovable = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// The dock never becomes key, so show the name directly from its tracking events.
final class BotHint: NSPanel {
    private let name = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(labelWithString: "")

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 10
        surface.layer?.masksToBounds = true
        contentView = surface
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byWordWrapping
        name.maximumNumberOfLines = 0
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        surface.addSubview(name)
        surface.addSubview(status)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ bot: Bot, beside row: NSRect, in screen: NSRect) {
        name.stringValue = bot.name
        status.stringValue = bot.activity.label
        status.sizeToFit()
        let limit = min(300, screen.width * 0.4)
        let size = name.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: limit, height: screen.height))
        let width = ceil(max(size.width, status.frame.width))
        let height = ceil(size.height)
        var frame = NSRect(x: 0, y: 0, width: width + 24, height: height + status.frame.height + 18)
        frame.origin.x = row.midX < screen.midX ? row.maxX + 13 : row.minX - 13 - frame.width
        frame.origin.y = max(screen.minY, min(screen.maxY - frame.height, round(row.midY - frame.height / 2)))
        setFrame(frame, display: false)
        status.setFrameOrigin(NSPoint(x: 12, y: 8))
        name.frame = NSRect(x: 12, y: status.frame.maxY + 2, width: width, height: height)
        if !isVisible { orderFrontRegardless() }
    }
}

final class Sidebar: NSView {
    static let width: CGFloat = 56, pitch: CGFloat = 46, start: CGFloat = 19, tail: CGFloat = 34
    private let faces: Faces
    var bots: [Bot] = [] {
        didSet {
            guard bots != oldValue else { return }
            if oldValue.map(\.id) != bots.map(\.id) { hover = nil }
            animateIfNeeded()
            refresh()
        }
    }
    var capacity = 1 { didSet { if oldValue != capacity { refresh() } } }
    var onOpen: ((Bot) -> Void)?
    var onMenu: ((Bot?, NSEvent) -> Void)?
    var onDrop: (() -> Void)?
    var onReorder: ((String, String) -> Void)?
    private var tracking = [NSTrackingArea]()
    private let hint = BotHint()
    private var offset = 0, scroll: CGFloat = 0
    private var pressed: String?
    private var clickedMenu = false
    private var dragging = false, sorting = false
    private var origin = NSPoint.zero, down = NSPoint.zero
    private var hover: Int? {
        didSet {
            guard hover != oldValue else { return }
            needsDisplay = true
            updateHint()
        }
    }
    private var clock: Timer?
    var sampleTime: Double?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        capsule.contains(convert(point, from: superview)) ? self : nil
    }
    private var capsule: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: 26, yRadius: 26) }
    private var shown: Range<Int> { offset..<min(bots.count, offset + capacity) }
    private func rect(_ i: Int) -> NSRect {
        NSRect(x: 5,y: Self.start + CGFloat(i - offset) * Self.pitch,width: 46,height: 46)
    }
    private func botAt(_ p: NSPoint) -> Int? { shown.first { rect($0).contains(p) } }
    private func point(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }
    private var menuRect: NSRect { NSRect(x: 6,y: bounds.maxY - Self.tail,width: 44,height: Self.tail) }

    init(faces: Faces) {
        self.faces = faces
        super.init(frame: .zero)
        setAccessibilityLabel("Grok Bot 侧边栏")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateRowTracking()
    }
    private func updateRowTracking() {
        // Enter/exit events also work when another app owns the key window.
        guard tracking.count != shown.count else { return }
        tracking.forEach { removeTrackingArea($0) }
        tracking = shown.map { index in
            let area = NSTrackingArea(rect: rect(index), options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            return area
        }
    }
    func refresh() {
        offset = max(0,min(offset,bots.count - capacity))
        updateRowTracking()
        removeAllToolTips()
        updateHint()
        addToolTip(menuRect, owner: "选择和排列 Bot" as NSString, userData: nil)
        needsDisplay = true
    }

    private func updateHint() {
        guard !dragging, let hover, shown.contains(hover), let window, window.isVisible,
              let screen = window.screen else {
            if hint.isVisible { hint.orderOut(nil) }
            return
        }
        let row = window.convertToScreen(convert(rect(hover), to: nil))
        hint.show(bots[hover], beside: row, in: screen.visibleFrame)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        hover = nil
        super.viewWillMove(toWindow: newWindow)
    }

    func animateIfNeeded() {
        let run = bots.contains { $0.activity.active } && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && sampleTime == nil
        if run && clock == nil {
            let timer = Timer(timeInterval: 1/30, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                self.needsDisplay = true
            }
            RunLoop.main.add(timer, forMode: .common)
            clock = timer
        } else if !run { clock?.invalidate(); clock = nil }
    }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5,dy: 0.5), xRadius: 25.5, yRadius: 25.5)
        let top = NSColor(rgb: dark ? 0x363841 : 0xFFFFFF)
        let bottom = NSColor(rgb: dark ? 0x191B21 : 0xEBEFF6)
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.94
        NSGradient(starting: top.withAlphaComponent(opacity),ending: bottom.withAlphaComponent(opacity))?.draw(in: capsule,angle: 90)
        (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.15).setStroke()
        border.stroke()
        NSColor.secondaryLabelColor.withAlphaComponent(0.42).setFill()
        NSBezierPath(roundedRect: NSRect(x: 19,y: 10,width: 18,height: 3), xRadius: 1.5,yRadius: 1.5).fill()
        let time = sampleTime ?? ProcessInfo.processInfo.systemUptime
        for i in shown {
            let bot = bots[i], r = rect(i)
            let active = bot.activity.active
            let accent = NSColor(rgb: bot.avatar.rgb(dark: dark) ?? 0x888888)
            if hover == i || active || pressed == bot.id {
                let fill = active ? accent : NSColor.labelColor
                fill.withAlphaComponent(pressed == bot.id ? 0.17 : active ? 0.12 : 0.075).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 1,dy: 1), xRadius: 16,yRadius: 16).fill()
            }
            let motion = active && (clock != nil || sampleTime != nil) ? Faces.motion(time + Double(i) * 0.43) : (frame:0,dy:0.0,angle:0.0)
            let size: CGFloat = pressed == bot.id ? 29 : (hover == i ? 36 : 33)
            if let image = faces.frame(bot.avatar,motion.frame,dark: dark) {
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: r.midX,yBy: r.midY - motion.dy)
                transform.rotate(byDegrees: motion.angle)
                transform.concat()
                image.draw(in: NSRect(x: -size/2,y: -size/2,width: size,height: size),from: .zero,operation: .sourceOver,fraction: 1,respectFlipped: true,hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            } else {
                let text = String(bot.name.prefix(1)) as NSString
                let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.boldSystemFont(ofSize: 18),.foregroundColor:accent]
                let size = text.size(withAttributes: attrs)
                text.draw(at: NSPoint(x: r.midX-size.width/2,y: r.midY-size.height/2),withAttributes: attrs)
            }
            if active || bot.activity.awaitingInput {
                let dot = NSBezierPath(ovalIn: NSRect(x: r.maxX-10,y: r.maxY-10,width: 6,height: 6))
                let color = bot.activity.awaitingInput ? NSColor.systemOrange : NSColor.systemGreen
                color.set()
                if bot.activity == .estimated || bot.activity == .waitingEstimated { dot.lineWidth = 1.5; dot.stroke() } else { dot.fill() }
            }
        }
        if bots.isEmpty {
            NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "选择 Bot")?.draw(in: NSRect(x: 16,y: 30,width: 24,height: 24))
        }
        NSColor.secondaryLabelColor.setFill()
        for x in [21,28,35] { NSBezierPath(ovalIn: NSRect(x: CGFloat(x)-2,y: bounds.maxY-21,width: 4,height: 4)).fill() }
        if bots.count > capacity {
            let height = CGFloat(capacity) * Self.pitch
            let fraction = height / CGFloat(bots.count)
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: 52,y: Self.start + fraction * CGFloat(offset),width: 2,height: fraction * CGFloat(capacity)),xRadius: 1,yRadius: 1).fill()
        }
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) { hover = botAt(point(event)) }
    override func mouseExited(with event: NSEvent) {
        // AppKit can deliver the adjacent row's entry before this exit.
        hover = botAt(point(event))
    }
    override func scrollWheel(with event: NSEvent) {
        guard bots.count > capacity else { return }
        scroll -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 24)
        let delta = Int(scroll / 24)
        guard delta != 0 else { return }
        scroll -= CGFloat(delta * 24)
        offset += delta
        refresh()
        hover = botAt(point(event))
    }
    override func rightMouseDown(with event: NSEvent) {
        hover = nil
        onMenu?(botAt(point(event)).map { bots[$0] },event)
    }
    override func mouseDown(with event: NSEvent) {
        hover = nil
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        down = NSEvent.mouseLocation
        origin = window?.frame.origin ?? .zero
        pressed = botAt(point(event)).map { bots[$0].id }
        clickedMenu = menuRect.contains(point(event)) || bots.isEmpty
        sorting = event.modifierFlags.contains(.option) && pressed != nil
        dragging = false
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x-down.x, dy = now.y-down.y
        guard dragging || hypot(dx,dy) > 4 else { return }
        dragging = true
        if sorting { hover = botAt(point(event)) }
        else { window?.setFrameOrigin(NSPoint(x: origin.x+dx,y: origin.y+dy)) }
    }
    override func mouseUp(with event: NSEvent) {
        let bot = botAt(point(event)).map { bots[$0] }
        let id = pressed
        pressed = nil
        needsDisplay = true
        if dragging {
            hover = nil
            if sorting {
                if let id, let bot { onReorder?(id,bot.id) }
            } else { onDrop?() }
        } else if clickedMenu { onMenu?(nil,event) }
        else if let bot, bot.id == id { onOpen?(bot) }
        dragging = false
        clickedMenu = false
    }
}
