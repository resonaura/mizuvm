import AppKit
import CoreGraphics
import MizuCore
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
    var session: VMDisplaySession?
    var usesAbsoluteMouse: Bool
    private let displayLayer = CALayer()
    private let cursorLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var aspectController: DisplayWindowAspectController?
    private var guestCursor: VMDisplaySession.GuestCursor?
    private var activeNSCursor: NSCursor?
    private var lastAppliedCursorImage: CGImage?

    var renderedGuestWidth: Int = 1024
    var renderedGuestHeight: Int = 768
    var displayRect: CGRect = .zero

    var buttonMask: UInt8 = 0
    var activeModifierFlags: NSEvent.ModifierFlags = []
    var suppressCaptureComboReleases = false
    var mouseCaptured = false
    var cursorIsHidden = false
    var captureGraceUntil: CFAbsoluteTime = 0

    // Subpixel accumulators for captured relative and absolute pointer motion
    var relAccumX: Double = 0
    var relAccumY: Double = 0
    var lastAbsoluteX: Double = 512
    var lastAbsoluteY: Double = 384

    private var windowObserver: NSObjectProtocol?
    private var becomeKeyObserver: NSObjectProtocol?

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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: activeNSCursor ?? .arrow)
    }

    var effectiveAbsolutePointer: Bool {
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
        cursorLayer.zPosition = 10
        cursorLayer.contentsGravity = .resize
        cursorLayer.isHidden = true
        cursorLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "contents": NSNull(),
            "frame": NSNull(),
            "hidden": NSNull(),
        ]
        layer?.addSublayer(cursorLayer)
    }

    func update(session newSession: VMDisplaySession, usesAbsoluteMouse: Bool) {
        self.usesAbsoluteMouse = usesAbsoluteMouse
        if self.session !== newSession {
            bindSession(newSession)
        }
        if let ctrl = aspectController {
            let lockChanged = ctrl.lockAspectRatio != newSession.lockAspectRatio
            let modeChanged = ctrl.scaleMode != newSession.scaleMode
            let retinaChanged = ctrl.retinaMode != newSession.retinaMode
            ctrl.lockAspectRatio = newSession.lockAspectRatio
            ctrl.scaleMode = newSession.scaleMode
            ctrl.retinaMode = newSession.retinaMode
            ctrl.backingScaleFactor = window?.backingScaleFactor ?? newSession.backingScaleFactor
            if (lockChanged || modeChanged || retinaChanged) && newSession.isConnected {
                ctrl.updateGuestResolution(
                    width: renderedGuestWidth,
                    height: renderedGuestHeight,
                    forceNative1x: newSession.scaleMode == .actualSize || retinaChanged,
                    animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                )
                if retinaChanged && newSession.dynamicResolution && !newSession.lockAspectRatio {
                    newSession.scheduleGuestResize(
                        canvasWidth: Int(bounds.width),
                        canvasHeight: Int(bounds.height)
                    )
                }
            }
        }
        if newSession.isMouseCaptured != mouseCaptured {
            setMouseCapture(newSession.isMouseCaptured)
        }
        layoutDisplayLayer()
    }

    func detachSession() {
        session?.onFrameImage = nil
        session?.onCursorChanged = nil
        session?.onFitWindowRequested = nil
        aspectController?.detach()
        aspectController = nil
        if let obs = windowObserver {
            NotificationCenter.default.removeObserver(obs)
            windowObserver = nil
        }
        if let obs = becomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            becomeKeyObserver = nil
        }
    }

    private func bindSession(_ newSession: VMDisplaySession) {
        session?.onFrameImage = nil
        session?.onCursorChanged = nil
        session?.onFitWindowRequested = nil
        session = newSession
        renderedGuestWidth = max(1, newSession.guestWidth)
        renderedGuestHeight = max(1, newSession.guestHeight)
        newSession.onFrameImage = { [weak self] image in
            self?.presentFrame(image)
        }
        newSession.onCursorChanged = { [weak self] cursor in
            self?.applyGuestCursor(cursor)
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
        if let existingCursor = newSession.latestGuestCursor {
            applyGuestCursor(existingCursor)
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
        if let obs = becomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            becomeKeyObserver = nil
        }
        if let win = window {
            win.acceptsMouseMovedEvents = true
            win.makeFirstResponder(self)
            let backing = max(1.0, win.backingScaleFactor)
            session?.backingScaleFactor = backing
            let ctrl = DisplayWindowAspectController(window: win, canvasView: self)
            ctrl.guestWidth = renderedGuestWidth
            ctrl.guestHeight = renderedGuestHeight
            ctrl.lockAspectRatio = session?.lockAspectRatio ?? true
            ctrl.scaleMode = session?.scaleMode ?? .fit
            ctrl.retinaMode = session?.retinaMode ?? false
            ctrl.backingScaleFactor = backing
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
            becomeKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.window?.makeFirstResponder(self)
                }
            }
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let backing = max(1.0, window?.backingScaleFactor ?? 1.0)
        session?.backingScaleFactor = backing
        aspectController?.backingScaleFactor = backing
        layoutDisplayLayer()
        if let session, session.isConnected, session.retinaMode {
            if session.scaleMode == .actualSize {
                aspectController?.updateGuestResolution(
                    width: renderedGuestWidth,
                    height: renderedGuestHeight,
                    forceNative1x: true,
                    animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                )
            } else if session.dynamicResolution && !session.lockAspectRatio {
                session.scheduleGuestResize(canvasWidth: Int(bounds.width), canvasHeight: Int(bounds.height))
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
           !session.lockAspectRatio {
            let scaled = RetinaDisplayMath.scaledGuestSize(
                canvasWidth: Int(bounds.width),
                canvasHeight: Int(bounds.height),
                retinaMode: session.retinaMode,
                backingScale: window?.backingScaleFactor ?? session.backingScaleFactor
            )
            if bounds.width >= 320, bounds.height >= 240, scaled.width >= 640, scaled.height >= 480 {
                session.scheduleGuestResize(canvasWidth: Int(bounds.width), canvasHeight: Int(bounds.height))
            }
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
        let backing = max(1.0, window?.backingScaleFactor ?? session?.backingScaleFactor ?? 1.0)
        let isRetina = session?.retinaMode ?? false

        let targetRect: CGRect
        switch mode {
        case .actualSize:
            let native = RetinaDisplayMath.nativePointSize(
                guestWidth: Int(gw),
                guestHeight: Int(gh),
                retinaMode: isRetina,
                backingScale: backing
            )
            let x = floor((bw - native.width) * 0.5)
            let y = floor((bh - native.height) * 0.5)
            targetRect = CGRect(x: x, y: y, width: native.width, height: native.height)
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
        layer?.contentsScale = backing
        displayLayer.contentsScale = backing
        displayLayer.frame = targetRect

        let physScaleX = (targetRect.width * backing) / gw
        let physScaleY = (targetRect.height * backing) / gh
        let isInteger = abs(physScaleX - round(physScaleX)) < 0.02 && abs(physScaleY - round(physScaleY)) < 0.02
        displayLayer.magnificationFilter = isInteger ? .nearest : .linear
        displayLayer.minificationFilter = .trilinear
        layoutCursorLayer()
    }

    func applyGuestCursor(_ cursor: VMDisplaySession.GuestCursor) {
        guestCursor = cursor
        if !cursor.isHidden, let img = cursor.image, cursor.width > 0, cursor.height > 0 {
            let nsImg = NSImage(cgImage: img, size: NSSize(width: cursor.width, height: cursor.height))
            activeNSCursor = NSCursor(image: nsImg, hotSpot: NSPoint(x: cursor.hotX, y: cursor.hotY))
        } else {
            activeNSCursor = nil
        }
        window?.invalidateCursorRects(for: self)
        layoutCursorLayer()
    }

    func layoutCursorLayer() {
        guard mouseCaptured,
              effectiveAbsolutePointer,
              let cursor = guestCursor,
              !cursor.isHidden,
              let img = cursor.image,
              cursor.width > 0,
              cursor.height > 0,
              displayRect.width > 0,
              displayRect.height > 0 else {
            cursorLayer.isHidden = true
            return
        }
        let scaleX = displayRect.width / CGFloat(max(1, renderedGuestWidth))
        let scaleY = displayRect.height / CGFloat(max(1, renderedGuestHeight))
        let px = displayRect.minX + (CGFloat(lastAbsoluteX) / CGFloat(max(1, renderedGuestWidth - 1))) * displayRect.width
        let py = displayRect.minY + (CGFloat(lastAbsoluteY) / CGFloat(max(1, renderedGuestHeight - 1))) * displayRect.height
        let frame = CGRect(
            x: px - CGFloat(cursor.hotX) * scaleX,
            y: py - CGFloat(cursor.hotY) * scaleY,
            width: max(1, CGFloat(cursor.width) * scaleX),
            height: max(1, CGFloat(cursor.height) * scaleY)
        )
        let backing = max(1.0, window?.backingScaleFactor ?? session?.backingScaleFactor ?? 1.0)
        cursorLayer.contentsScale = backing
        cursorLayer.magnificationFilter = displayLayer.magnificationFilter
        cursorLayer.minificationFilter = .trilinear
        if lastAppliedCursorImage !== img {
            lastAppliedCursorImage = img
            cursorLayer.contents = img
        }
        cursorLayer.frame = frame
        cursorLayer.isHidden = false
    }

    // MARK: - Input Overrides (helpers live in VMCanvasNSView+Input.swift)

    override func mouseMoved(with event: NSEvent) { sendPointerMotion(event, isDrag: false) }
    override func mouseDown(with event: NSEvent) { handleButtonDown(0x01, event: event) }
    override func mouseUp(with event: NSEvent) { handleButtonUp(0x01, event: event) }
    override func mouseDragged(with event: NSEvent) { sendPointerMotion(event, isDrag: true) }
    override func rightMouseDown(with event: NSEvent) { handleButtonDown(0x04, event: event) }
    override func rightMouseUp(with event: NSEvent) { handleButtonUp(0x04, event: event) }
    override func rightMouseDragged(with event: NSEvent) { sendPointerMotion(event, isDrag: true) }
    override func otherMouseDown(with event: NSEvent) { handleButtonDown(0x02, event: event) }
    override func otherMouseUp(with event: NSEvent) { handleButtonUp(0x02, event: event) }
    override func otherMouseDragged(with event: NSEvent) { sendPointerMotion(event, isDrag: true) }
    override func scrollWheel(with event: NSEvent) { handleScrollWheel(event) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handlePerformKeyEquivalent(event) ? true : super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) { handleKeyDown(event) }
    override func keyUp(with event: NSEvent) { handleKeyUp(event) }
    override func flagsChanged(with event: NSEvent) { handleFlagsChanged(event) }
}
