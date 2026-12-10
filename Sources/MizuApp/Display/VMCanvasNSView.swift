import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

struct VMCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var session: VMDisplaySession
    let usesAbsoluteMouse: Bool

    func makeNSView(context: Context) -> VMCanvasNSView {
        VMCanvasNSView(session: session, usesAbsoluteMouse: usesAbsoluteMouse)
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
    private var aspectController: DisplayWindowAspectController?

    private var renderedGuestWidth: Int = 1024
    private var renderedGuestHeight: Int = 768
    private var displayRect: CGRect = .zero

    private var buttonMask: UInt8 = 0
    private var activeModifierFlags: NSEvent.ModifierFlags = []
    private var mouseCaptured = false
    private var cursorIsHidden = false
    private var captureGraceUntil: CFAbsoluteTime = 0

    // Subpixel accumulators for captured relative and absolute pointer motion
    private var relAccumX: Double = 0
    private var relAccumY: Double = 0
    private var lastAbsoluteX: Double = 512
    private var lastAbsoluteY: Double = 384

    private var windowObserver: NSObjectProtocol?

    init(session: VMDisplaySession, usesAbsoluteMouse: Bool) {
        self.session = session
        self.usesAbsoluteMouse = usesAbsoluteMouse
        self.renderedGuestWidth = max(1, session.guestWidth)
        self.renderedGuestHeight = max(1, session.guestHeight)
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

    private var effectiveAbsolutePointer: Bool {
        session?.isAbsolutePointer ?? usesAbsoluteMouse
    }

    private func setupLayer() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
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
        if let ctrl = aspectController {
            let lockChanged = ctrl.lockAspectRatio != newSession.lockAspectRatio
            let modeChanged = ctrl.scaleMode != newSession.scaleMode
            ctrl.lockAspectRatio = newSession.lockAspectRatio
            ctrl.scaleMode = newSession.scaleMode
            if (lockChanged || modeChanged) && newSession.isConnected {
                ctrl.updateGuestResolution(
                    width: renderedGuestWidth,
                    height: renderedGuestHeight,
                    forceNative1x: newSession.scaleMode == .actualSize,
                    animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                )
            }
        }
        if newSession.isMouseCaptured != mouseCaptured {
            setMouseCapture(newSession.isMouseCaptured)
        }
        layoutDisplayLayer()
    }

    func detachSession() {
        session?.onFrameImage = nil
        session?.onFitWindowRequested = nil
        aspectController?.detach()
        aspectController = nil
        if let obs = windowObserver {
            NotificationCenter.default.removeObserver(obs)
            windowObserver = nil
        }
    }

    private func bindSession(_ newSession: VMDisplaySession) {
        session?.onFrameImage = nil
        session?.onFitWindowRequested = nil
        session = newSession
        renderedGuestWidth = max(1, newSession.guestWidth)
        renderedGuestHeight = max(1, newSession.guestHeight)
        newSession.onFrameImage = { [weak self] image in
            self?.presentFrame(image)
        }
        newSession.onFitWindowRequested = { [weak self] native1x in
            guard let self else { return }
            self.aspectController?.updateGuestResolution(
                width: self.renderedGuestWidth,
                height: self.renderedGuestHeight,
                forceNative1x: native1x,
                animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            )
        }
        if let existing = newSession.latestImage {
            presentFrame(existing)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        aspectController?.detach()
        aspectController = nil
        if let obs = windowObserver {
            NotificationCenter.default.removeObserver(obs)
            windowObserver = nil
        }
        if let win = window {
            win.acceptsMouseMovedEvents = true
            win.makeFirstResponder(self)
            let ctrl = DisplayWindowAspectController(window: win, canvasView: self)
            ctrl.guestWidth = renderedGuestWidth
            ctrl.guestHeight = renderedGuestHeight
            ctrl.lockAspectRatio = session?.lockAspectRatio ?? true
            ctrl.scaleMode = session?.scaleMode ?? .fit
            aspectController = ctrl

            if session?.isConnected == true {
                ctrl.updateGuestResolution(
                    width: renderedGuestWidth,
                    height: renderedGuestHeight,
                    forceNative1x: false,
                    animate: false
                )
            }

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
        // Only auto-push freeform guest resolution when Lock Aspect Ratio is disabled
        // so aspect-locked window resizes stay instantaneous with zero resolution bounce.
        if let session,
           session.isConnected,
           session.dynamicResolution,
           !session.lockAspectRatio,
           bounds.width >= 640, bounds.height >= 480 {
            session.scheduleGuestResize(width: Int(bounds.width), height: Int(bounds.height))
        }
    }

    private func presentFrame(_ image: CGImage) {
        let sizeChanged = (image.width != renderedGuestWidth || image.height != renderedGuestHeight)
        renderedGuestWidth = max(1, image.width)
        renderedGuestHeight = max(1, image.height)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.contents = image
        layoutDisplayLayer(imageWidth: renderedGuestWidth, imageHeight: renderedGuestHeight)
        CATransaction.commit()

        if sizeChanged || aspectController != nil {
            aspectController?.updateGuestResolution(
                width: renderedGuestWidth,
                height: renderedGuestHeight,
                forceNative1x: false,
                animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            )
        }
    }

    private func layoutDisplayLayer(imageWidth: Int? = nil, imageHeight: Int? = nil) {
        let gw = CGFloat(max(1, imageWidth ?? renderedGuestWidth))
        let gh = CGFloat(max(1, imageHeight ?? renderedGuestHeight))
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

        displayRect = targetRect
        displayLayer.frame = targetRect

        let backing = window?.backingScaleFactor ?? 1.0
        let physScaleX = (targetRect.width * backing) / gw
        let physScaleY = (targetRect.height * backing) / gh
        let isInteger = abs(physScaleX - round(physScaleX)) < 0.02 && abs(physScaleY - round(physScaleY)) < 0.02
        displayLayer.magnificationFilter = isInteger ? .nearest : .linear
        displayLayer.minificationFilter = .trilinear
    }

    // MARK: - Mouse Capture & Accurate Pointer Mapping

    func setMouseCapture(_ capture: Bool) {
        guard capture != mouseCaptured else { return }
        mouseCaptured = capture
        session?.isMouseCaptured = capture
        relAccumX = 0
        relAccumY = 0

        if capture {
            window?.makeFirstResponder(self)
            warpCursorToCanvasCenter()
            captureGraceUntil = CFAbsoluteTimeGetCurrent() + 0.05
            CGAssociateMouseAndMouseCursorPosition(0)
            if !cursorIsHidden {
                NSCursor.hide()
                cursorIsHidden = true
            }
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            if cursorIsHidden {
                NSCursor.unhide()
                cursorIsHidden = false
            }
        }
    }

    func releaseMouseCapture() {
        setMouseCapture(false)
    }

    /// Moves the host cursor inside the display canvas before disassociating so clicks
    /// initiated from the toolbar or Touch Bar immediately route to this view.
    private func warpCursorToCanvasCenter() {
        guard let win = window, let primaryScreen = NSScreen.screens.first else { return }
        let localCenter = NSPoint(x: bounds.midX, y: bounds.midY)
        let winPt = convert(localCenter, to: nil)
        let screenPt = win.convertPoint(toScreen: winPt)
        let cgPt = CGPoint(x: screenPt.x, y: primaryScreen.frame.height - screenPt.y)
        CGWarpMouseCursorPosition(cgPt)
    }

    private func absoluteGuestPoint(from event: NSEvent, requireInsideRect: Bool) -> (Int, Int)? {
        let rect = displayRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let pt = convert(event.locationInWindow, from: nil)
        if requireInsideRect && !rect.contains(pt) {
            return nil
        }
        let gw = Double(max(1, renderedGuestWidth))
        let gh = Double(max(1, renderedGuestHeight))
        let nx = max(0.0, min(1.0, (Double(pt.x) - Double(rect.minX)) / Double(rect.width)))
        let ny = max(0.0, min(1.0, (Double(pt.y) - Double(rect.minY)) / Double(rect.height)))
        let gx = Int(round(nx * (gw - 1)))
        let gy = Int(round(ny * (gh - 1)))
        lastAbsoluteX = Double(gx)
        lastAbsoluteY = Double(gy)
        return (gx, gy)
    }

    private func sendPointerMotion(_ event: NSEvent, isDrag: Bool) {
        guard let session, session.isConnected else { return }

        if effectiveAbsolutePointer {
            if mouseCaptured {
                if CFAbsoluteTimeGetCurrent() < captureGraceUntil { return }
                let gw = Double(max(1, renderedGuestWidth))
                let gh = Double(max(1, renderedGuestHeight))
                let scaleX = displayRect.width > 0 ? (gw / Double(displayRect.width)) : 1.0
                let scaleY = displayRect.height > 0 ? (gh / Double(displayRect.height)) : 1.0
                lastAbsoluteX = max(0, min(gw - 1, lastAbsoluteX + Double(event.deltaX) * scaleX))
                lastAbsoluteY = max(0, min(gh - 1, lastAbsoluteY + Double(event.deltaY) * scaleY))
                session.sendPointer(x: Int(round(lastAbsoluteX)), y: Int(round(lastAbsoluteY)), buttonMask: buttonMask)
            } else if let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: !isDrag) {
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
            }
            return
        }

        // Relative PS/2 pointer mode (Windows 95 / 98 / ME, BIOS, DOS, games):
        // Never emit pointer motion until captured so the guest cursor never drifts away.
        guard mouseCaptured else { return }
        if CFAbsoluteTimeGetCurrent() < captureGraceUntil { return }
        relAccumX += Double(event.deltaX)
        relAccumY += Double(event.deltaY)
        let dx = Int(relAccumX.rounded(.towardZero))
        let dy = Int(relAccumY.rounded(.towardZero))
        if dx != 0 || dy != 0 {
            relAccumX -= Double(dx)
            relAccumY -= Double(dy)
            session.sendRelativePointer(dx: dx, dy: dy, buttonMask: buttonMask)
        }
    }

    private func sendPointerButtons(_ event: NSEvent) {
        guard let session, session.isConnected else { return }
        if effectiveAbsolutePointer {
            if mouseCaptured {
                session.sendPointer(x: Int(round(lastAbsoluteX)), y: Int(round(lastAbsoluteY)), buttonMask: buttonMask)
            } else if let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: false) {
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
            }
        } else if mouseCaptured {
            session.sendRelativePointer(dx: 0, dy: 0, buttonMask: buttonMask)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        sendPointerMotion(event, isDrag: false)
    }

    private func handleButtonDown(_ bit: UInt8, event: NSEvent) {
        window?.makeFirstResponder(self)
        if !effectiveAbsolutePointer && !mouseCaptured {
            setMouseCapture(true)
            return
        }
        buttonMask |= bit
        sendPointerButtons(event)
    }

    private func handleButtonUp(_ bit: UInt8, event: NSEvent) {
        guard effectiveAbsolutePointer || mouseCaptured else { return }
        buttonMask &= ~bit
        sendPointerButtons(event)
    }

    override func mouseDown(with event: NSEvent) { handleButtonDown(0x01, event: event) }
    override func mouseUp(with event: NSEvent) { handleButtonUp(0x01, event: event) }
    override func mouseDragged(with event: NSEvent) { sendPointerMotion(event, isDrag: true) }

    override func rightMouseDown(with event: NSEvent) { handleButtonDown(0x04, event: event) }
    override func rightMouseUp(with event: NSEvent) { handleButtonUp(0x04, event: event) }
    override func rightMouseDragged(with event: NSEvent) { sendPointerMotion(event, isDrag: true) }

    override func otherMouseDown(with event: NSEvent) { handleButtonDown(0x02, event: event) }
    override func otherMouseUp(with event: NSEvent) { handleButtonUp(0x02, event: event) }
    override func otherMouseDragged(with event: NSEvent) { sendPointerMotion(event, isDrag: true) }

    override func scrollWheel(with event: NSEvent) {
        guard let session, session.isConnected else { return }
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.1 else { return }
        let wheelBit: UInt8 = dy > 0 ? 0x08 : 0x10

        if effectiveAbsolutePointer {
            if mouseCaptured {
                let x = Int(round(lastAbsoluteX))
                let y = Int(round(lastAbsoluteY))
                session.sendPointer(x: x, y: y, buttonMask: buttonMask | wheelBit)
                session.sendPointer(x: x, y: y, buttonMask: buttonMask)
            } else if let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: true) {
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask | wheelBit)
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
            }
        } else if mouseCaptured {
            session.sendRelativePointer(dx: 0, dy: 0, buttonMask: buttonMask | wheelBit)
            session.sendRelativePointer(dx: 0, dy: 0, buttonMask: buttonMask)
        }
    }

    // MARK: - Keyboard Input

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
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
