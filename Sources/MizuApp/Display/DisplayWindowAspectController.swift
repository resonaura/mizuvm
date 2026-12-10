import AppKit
import Foundation
import MizuCore

/// Forwarding `NSWindowDelegate` proxy that keeps a VM display window's inner canvas
/// locked to the guest framebuffer's aspect ratio (accounting for macOS unified titlebar/toolbar
/// chrome height) while preserving SwiftUI's internal `NSWindowDelegate`.
@MainActor
final class DisplayWindowAspectController: NSObject, NSWindowDelegate {
    private weak var window: NSWindow?
    private weak var canvasView: NSView?
    private nonisolated(unsafe) weak var forwardedDelegate: NSWindowDelegate?

    var guestWidth: Int = 1024
    var guestHeight: Int = 768
    var lockAspectRatio: Bool = true
    var scaleMode: DisplayScaleMode = .fit
    var retinaMode: Bool = false
    var backingScaleFactor: CGFloat = 1.0

    private var hasAdaptedOnce = false
    private var lastAdaptedAspect: Double = 0
    private var isProgrammaticResize = false

    init(window: NSWindow, canvasView: NSView) {
        self.window = window
        self.canvasView = canvasView
        super.init()
        if let existing = window.delegate, existing !== self {
            self.forwardedDelegate = existing
        }
        window.delegate = self
    }

    func detach() {
        if let win = window, win.delegate === self {
            win.delegate = forwardedDelegate
        }
        forwardedDelegate = nil
        window = nil
        canvasView = nil
    }

    // MARK: - NSWindowDelegate Forwarding (preserves SwiftUI WindowGroup lifecycle)

    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(NSWindowDelegate.windowWillResize(_:to:)) {
            return true
        }
        if super.responds(to: aSelector) {
            return true
        }
        return forwardedDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if aSelector != #selector(NSWindowDelegate.windowWillResize(_:to:)),
           let target = forwardedDelegate,
           target.responds(to: aSelector) {
            return target
        }
        return super.forwardingTarget(for: aSelector)
    }

    // MARK: - Aspect-Locked Live Resize

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let baseSize = forwardedDelegate?.windowWillResize?(sender, to: frameSize) ?? frameSize
        guard !isProgrammaticResize,
              lockAspectRatio,
              scaleMode == .fit,
              !sender.styleMask.contains(.fullScreen),
              guestWidth > 0, guestHeight > 0 else {
            return baseSize
        }

        let chrome = chromeInset(for: sender)
        return Self.constrainedWindowSize(
            currentFrame: sender.frame.size,
            proposedFrame: baseSize,
            chromeSize: chrome,
            guestSize: NSSize(width: guestWidth, height: guestHeight),
            minCanvasSize: NSSize(width: 480, height: 320)
        )
    }

    /// Automatically adapts the window to match a new guest resolution / aspect ratio
    /// without jarring jumps or letterbox bars.
    func updateGuestResolution(width: Int, height: Int, forceNative1x: Bool = false, animate: Bool = true) {
        guard width > 0, height > 0 else { return }
        guestWidth = width
        guestHeight = height

        guard let win = window,
              !win.styleMask.contains(.fullScreen),
              !win.inLiveResize else { return }
        guard forceNative1x || (lockAspectRatio && scaleMode != .fill) else { return }

        let newAspect = Double(width) / Double(height)
        let aspectChanged = abs(newAspect - lastAdaptedAspect) > 0.015
        guard forceNative1x || !hasAdaptedOnce || aspectChanged else { return }

        let chrome = chromeInset(for: win)
        let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxCanvasW = max(480, floor(visible.width * 0.88 - chrome.width))
        let maxCanvasH = max(320, floor(visible.height * 0.86 - chrome.height))

        let desiredCanvas: NSSize
        if forceNative1x || !hasAdaptedOnce || scaleMode == .actualSize {
            let nativePoints = RetinaDisplayMath.nativePointSize(
                guestWidth: width,
                guestHeight: height,
                retinaMode: retinaMode,
                backingScale: backingScaleFactor
            )
            desiredCanvas = Self.fittedCanvasSize(
                targetWidth: nativePoints.width,
                aspect: CGFloat(newAspect),
                maxWidth: maxCanvasW,
                maxHeight: maxCanvasH,
                minWidth: 480,
                minHeight: 320
            )
        } else {
            // Preserve current comfortable width when the guest changes aspect ratio (e.g. BIOS 720x400 -> 800x600)
            let currentCanvasW = max(480, canvasView?.bounds.width ?? (win.frame.width - chrome.width))
            desiredCanvas = Self.fittedCanvasSize(
                targetWidth: currentCanvasW,
                aspect: CGFloat(newAspect),
                maxWidth: maxCanvasW,
                maxHeight: maxCanvasH,
                minWidth: 480,
                minHeight: 320
            )
        }

        let targetFrameW = desiredCanvas.width + chrome.width
        let targetFrameH = desiredCanvas.height + chrome.height
        let oldFrame = win.frame

        // Anchor top-left corner so titlebar stays steady, then clamp inside visible screen bounds
        var newX = oldFrame.origin.x
        var newY = oldFrame.maxY - targetFrameH
        if newX + targetFrameW > visible.maxX {
            newX = max(visible.minX, visible.maxX - targetFrameW)
        }
        if newX < visible.minX {
            newX = visible.minX
        }
        if newY < visible.minY {
            newY = visible.minY
        }
        if newY + targetFrameH > visible.maxY {
            newY = max(visible.minY, visible.maxY - targetFrameH)
        }

        let targetFrame = NSRect(x: round(newX), y: round(newY), width: round(targetFrameW), height: round(targetFrameH))
        let wasAlreadyAdapted = hasAdaptedOnce
        hasAdaptedOnce = true
        lastAdaptedAspect = newAspect

        if abs(targetFrame.width - oldFrame.width) < 1.5 && abs(targetFrame.height - oldFrame.height) < 1.5 {
            return
        }
        isProgrammaticResize = true
        win.setFrame(targetFrame, display: true, animate: animate && wasAlreadyAdapted)
        isProgrammaticResize = false
    }

    private func chromeInset(for win: NSWindow) -> NSSize {
        if let canvas = canvasView, canvas.bounds.width > 10, canvas.bounds.height > 10 {
            let cw = max(0, win.frame.width - canvas.bounds.width)
            let ch = max(0, win.frame.height - canvas.bounds.height)
            return NSSize(width: cw, height: ch)
        }
        let layoutRect = win.contentLayoutRect
        let cw = max(0, win.frame.width - layoutRect.width)
        let ch = max(0, win.frame.height - layoutRect.height)
        return NSSize(width: cw, height: ch)
    }

    // MARK: - Pure Aspect Geometry Math

    static func constrainedWindowSize(
        currentFrame: NSSize,
        proposedFrame: NSSize,
        chromeSize: NSSize,
        guestSize: NSSize,
        minCanvasSize: NSSize
    ) -> NSSize {
        let aspect = max(0.25, guestSize.width / max(1, guestSize.height))
        let dw = abs(proposedFrame.width - currentFrame.width)
        let dh = abs(proposedFrame.height - currentFrame.height)

        var canvasW = max(1, proposedFrame.width - chromeSize.width)
        var canvasH = max(1, proposedFrame.height - chromeSize.height)

        if dw >= dh {
            canvasH = round(canvasW / aspect)
        } else {
            canvasW = round(canvasH * aspect)
        }

        if canvasW < minCanvasSize.width {
            canvasW = minCanvasSize.width
            canvasH = round(canvasW / aspect)
        }
        if canvasH < minCanvasSize.height {
            canvasH = minCanvasSize.height
            canvasW = round(canvasH * aspect)
        }

        return NSSize(width: canvasW + chromeSize.width, height: canvasH + chromeSize.height)
    }

    static func fittedCanvasSize(
        targetWidth: CGFloat,
        aspect: CGFloat,
        maxWidth: CGFloat,
        maxHeight: CGFloat,
        minWidth: CGFloat,
        minHeight: CGFloat
    ) -> NSSize {
        var w = max(minWidth, min(maxWidth, targetWidth))
        var h = round(w / max(0.25, aspect))
        if h > maxHeight {
            h = maxHeight
            w = round(h * aspect)
        }
        if h < minHeight {
            h = minHeight
            w = round(h * aspect)
        }
        if w > maxWidth {
            w = maxWidth
            h = round(w / max(0.25, aspect))
        }
        return NSSize(width: max(1, w), height: max(1, h))
    }
}
