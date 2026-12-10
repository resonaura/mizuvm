import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

struct VMCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var session: VMDisplaySession
    let usesAbsoluteMouse: Bool

    func makeNSView(context: Context) -> VMCanvasNSView {
        let view = VMCanvasNSView(session: session, usesAbsoluteMouse: usesAbsoluteMouse)
        return view
    }

    func updateNSView(_ nsView: VMCanvasNSView, context: Context) {
        nsView.update(session: session, usesAbsoluteMouse: usesAbsoluteMouse)
    }

    static func dismantleNSView(_ nsView: VMCanvasNSView, coordinator: ()) {
        nsView.releaseMouseCapture()
        nsView.detachSession()
    }
}

@MainActor
final class VMCanvasNSView: NSView {
    private weak var session: VMDisplaySession?
    private var usesAbsoluteMouse: Bool
    private let displayLayer = CALayer()
    private var trackingArea: NSTrackingArea?

    private var buttonMask: UInt8 = 0
    private var activeModifierFlags: NSEvent.ModifierFlags = []
    private var mouseCaptured = false
    private var virtualX: Double = 320
    private var virtualY: Double = 240
    private var windowObserver: NSObjectProtocol?

    init(session: VMDisplaySession, usesAbsoluteMouse: Bool) {
        self.session = session
        self.usesAbsoluteMouse = usesAbsoluteMouse
        super.init(frame: .zero)
        setupLayer()
        bindSession(session)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    private func setupLayer() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1.0).cgColor
        displayLayer.contentsGravity = .resize
        displayLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "contents": NSNull(),
            "frame": NSNull(),
        ]
        layer?.addSublayer(displayLayer)
    }

    func update(session newSession: VMDisplaySession, usesAbsoluteMouse: Bool) {
        self.usesAbsoluteMouse = usesAbsoluteMouse
        if self.session !== newSession {
            bindSession(newSession)
        }
        if newSession.isMouseCaptured != mouseCaptured {
            setMouseCapture(newSession.isMouseCaptured)
        }
        layoutDisplayLayer()
    }

    func detachSession() {
        session?.onFrameImage = nil
        if let obs = windowObserver {
            NotificationCenter.default.removeObserver(obs)
            windowObserver = nil
        }
    }

    private func bindSession(_ newSession: VMDisplaySession) {
        session?.onFrameImage = nil
        session = newSession
        newSession.onFrameImage = { [weak self] image in
            self?.presentFrame(image)
        }
        if let existing = newSession.latestImage {
            presentFrame(existing)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let obs = windowObserver {
            NotificationCenter.default.removeObserver(obs)
            windowObserver = nil
        }
        if let win = window {
            win.acceptsMouseMovedEvents = true
            win.makeFirstResponder(self)
            windowObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.releaseMouseCapture()
                }
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func layout() {
        super.layout()
        layoutDisplayLayer()
        if let session, session.isConnected, session.dynamicResolution, bounds.width >= 640, bounds.height >= 480 {
            let scale = window?.backingScaleFactor ?? 1.0
            // Request logical point size (crisp 2x Retina integer upscale for Vista/7/XP!)
            // or native pixel size capped cleanly so UI fonts stay comfortable.
            _ = scale
            session.scheduleGuestResize(width: Int(bounds.width), height: Int(bounds.height))
        }
    }

    private func presentFrame(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.contents = image
        layoutDisplayLayer(imageWidth: image.width, imageHeight: image.height)
        CATransaction.commit()
    }

    private func layoutDisplayLayer(imageWidth: Int? = nil, imageHeight: Int? = nil) {
        let gw = CGFloat(max(1, imageWidth ?? session?.guestWidth ?? 1024))
        let gh = CGFloat(max(1, imageHeight ?? session?.guestHeight ?? 768))
        let bw = max(1, bounds.width)
        let bh = max(1, bounds.height)
        let mode = session?.scaleMode ?? .fit

        let targetRect: CGRect
        switch mode {
        case .actualSize:
            let x = floor((bw - gw) * 0.5)
            let y = floor((bh - gh) * 0.5)
            targetRect = CGRect(x: x, y: y, width: gw, height: gh)
        case .fill:
            targetRect = bounds
        case .fit:
            let scale = min(bw / gw, bh / gh)
            let dw = floor(gw * scale)
            let dh = floor(gh * scale)
            let x = floor((bw - dw) * 0.5)
            let y = floor((bh - dh) * 0.5)
            targetRect = CGRect(x: x, y: y, width: dw, height: dh)
        }

        displayLayer.frame = targetRect

        // Sharp nearest scaling at exact integer physical pixel ratios (e.g. 1x or 2x Retina), linear otherwise
        let backing = window?.backingScaleFactor ?? 1.0
        let physScaleX = (targetRect.width * backing) / gw
        let physScaleY = (targetRect.height * backing) / gh
        let isInteger = abs(physScaleX - round(physScaleX)) < 0.02 && abs(physScaleY - round(physScaleY)) < 0.02
        displayLayer.magnificationFilter = isInteger ? .nearest : .linear
        displayLayer.minificationFilter = .trilinear
    }

    // MARK: - Mouse Capture & Mapping

    func setMouseCapture(_ capture: Bool) {
        guard capture != mouseCaptured else { return }
        mouseCaptured = capture
        session?.isMouseCaptured = capture
        if capture {
            virtualX = Double(session?.guestWidth ?? 640) * 0.5
            virtualY = Double(session?.guestHeight ?? 480) * 0.5
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
        }
    }

    func releaseMouseCapture() {
        setMouseCapture(false)
    }

    private func guestPoint(from event: NSEvent) -> (Int, Int)? {
        guard let session else { return nil }
        let gw = Double(max(1, session.guestWidth))
        let gh = Double(max(1, session.guestHeight))

        if mouseCaptured {
            virtualX = max(0, min(gw - 1, virtualX + Double(event.deltaX)))
            virtualY = max(0, min(gh - 1, virtualY + Double(event.deltaY)))
            return (Int(virtualX), Int(virtualY))
        }

        let pt = convert(event.locationInWindow, from: nil)
        let rect = displayLayer.frame
        guard rect.width > 0, rect.height > 0 else { return nil }
        let nx = max(0.0, min(1.0, (Double(pt.x) - Double(rect.minX)) / Double(rect.width)))
        let ny = max(0.0, min(1.0, (Double(pt.y) - Double(rect.minY)) / Double(rect.height)))
        return (Int(nx * (gw - 1)), Int(ny * (gh - 1)))
    }

    private func sendMouse(_ event: NSEvent) {
        guard let (gx, gy) = guestPoint(from: event) else { return }
        session?.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
    }

    override func mouseMoved(with event: NSEvent) {
        sendMouse(event)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if !usesAbsoluteMouse && !mouseCaptured {
            setMouseCapture(true)
            return
        }
        buttonMask |= 0x01
        sendMouse(event)
    }

    override func mouseUp(with event: NSEvent) {
        buttonMask &= ~0x01
        sendMouse(event)
    }

    override func mouseDragged(with event: NSEvent) {
        sendMouse(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttonMask |= 0x04
        sendMouse(event)
    }

    override func rightMouseUp(with event: NSEvent) {
        buttonMask &= ~0x04
        sendMouse(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        sendMouse(event)
    }

    override func otherMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttonMask |= 0x02
        sendMouse(event)
    }

    override func otherMouseUp(with event: NSEvent) {
        buttonMask &= ~0x02
        sendMouse(event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        sendMouse(event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let (gx, gy) = guestPoint(from: event) else { return }
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.1 else { return }
        let wheelBit: UInt8 = dy > 0 ? 0x08 : 0x10
        session?.sendPointer(x: gx, y: gy, buttonMask: buttonMask | wheelBit)
        session?.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
    }

    // MARK: - Keyboard Input

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Allow standard macOS window commands unless mouse is captured
        if !mouseCaptured && event.modifierFlags.contains(.command) {
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if ["q", "w", "m", "h", ","].contains(chars) {
                return super.performKeyEquivalent(with: event)
            }
        }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first?.value
        session?.sendKey(down: true, macKeyCode: event.keyCode, unicodeScalar: scalar)
    }

    override func keyUp(with event: NSEvent) {
        let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first?.value
        session?.sendKey(down: false, macKeyCode: event.keyCode, unicodeScalar: scalar)
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Release captured mouse on Control + Option
        if mouseCaptured && flags.contains([.control, .option]) {
            releaseMouseCapture()
            activeModifierFlags = flags
            return
        }

        let kc = event.keyCode
        let isDown: Bool
        switch kc {
        case 0x38, 0x3C: isDown = flags.contains(.shift)
        case 0x3B, 0x3E: isDown = flags.contains(.control)
        case 0x3A, 0x3D: isDown = flags.contains(.option)
        case 0x37, 0x36: isDown = flags.contains(.command)
        case 0x39:       isDown = flags.contains(.capsLock)
        default:
            isDown = flags.rawValue > activeModifierFlags.rawValue
        }
        activeModifierFlags = flags
        session?.sendKey(down: isDown, macKeyCode: kc)
    }
}
