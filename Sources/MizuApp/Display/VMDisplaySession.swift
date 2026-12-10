import AppKit
import Combine
import CoreGraphics
import Foundation
import MizuCore

enum DisplayScaleMode: String, CaseIterable, Identifiable {
    case fit = "Fit Window"
    case actualSize = "Actual Size (1:1)"
    case fill = "Fill Window"
    var id: String { rawValue }
}

@MainActor
final class VMDisplaySession: ObservableObject {
    let vmId: UUID
    let socketPath: String
    let dynamicResolution: Bool

    @Published var isConnected = false
    @Published var guestWidth = 1024
    @Published var guestHeight = 768
    @Published var fps = 0
    @Published var statusText = "Connecting to display…"
    @Published var isMouseCaptured = false
    @Published var isAbsolutePointer: Bool
    @Published var scaleMode: DisplayScaleMode = .fit
    @Published var lockAspectRatio: Bool = true
    @Published var retinaMode: Bool
    var backingScaleFactor: CGFloat = 1.0

    struct GuestCursor {
        let image: CGImage?
        let width: Int
        let height: Int
        let hotX: Int
        let hotY: Int
        let isHidden: Bool
    }

    /// Direct low-latency hook for `VMCanvasNSView` to paint straight onto its CALayer
    /// without forcing SwiftUI view hierarchy diffs at 60 FPS.
    var onFrameImage: ((CGImage) -> Void)?
    /// Direct low-latency hook for hardware guest cursor shape changes (`-314` AlphaCursor / `-239` RichCursor).
    var onCursorChanged: ((GuestCursor) -> Void)?
    /// Callback invoked whenever the user asks the window to snap cleanly to the guest aspect ratio.
    var onFitWindowRequested: ((Bool) -> Void)?
    private(set) var latestImage: CGImage?
    private(set) var latestGuestCursor: GuestCursor?

    private var client: RfbClient?
    private var resizeDebounceTask: Task<Void, Never>?
    private var lastRequestedSize: (Int, Int)?
    private var frameCounter = 0
    private var fpsWindowStart = CFAbsoluteTimeGetCurrent()

    // Lock-protected latest-frame coalescing slot prevents MainActor backlog at high FPS
    private let frameSlotLock = NSLock()
    private nonisolated(unsafe) var pendingFramebuffer: RfbFramebuffer?
    private nonisolated(unsafe) var frameFlushScheduled = false

    init(
        vmId: UUID,
        socketPath: String,
        dynamicResolution: Bool,
        retinaMode: Bool = false,
        initialAbsolutePointer: Bool = true
    ) {
        self.vmId = vmId
        self.socketPath = socketPath
        self.dynamicResolution = dynamicResolution
        self.retinaMode = retinaMode
        self.isAbsolutePointer = initialAbsolutePointer
    }

    func connect() {
        guard client == nil else { return }
        statusText = "Connecting to display…"
        let rfb = RfbClient(socketPath: socketPath) { [weak self] event in
            self?.handleRfbEvent(event)
        }
        client = rfb
        rfb.start(retrySeconds: 15.0)
    }

    func disconnect() {
        resizeDebounceTask?.cancel()
        resizeDebounceTask = nil
        client?.stop()
        client = nil
        isConnected = false
        isMouseCaptured = false
        statusText = "Disconnected"
    }

    func sendKey(down: Bool, macKeyCode: UInt16, unicodeScalar: UInt32? = nil) {
        guard let mapped = KeyCodeMap.map(macKeyCode: macKeyCode, unicodeScalar: unicodeScalar) else { return }
        client?.sendKey(down: down, keysym: mapped.fallbackKeysym, xtScancode: mapped.xtScancode)
    }

    func sendRawKey(down: Bool, keysym: UInt32, xtScancode: UInt32) {
        client?.sendKey(down: down, keysym: keysym, xtScancode: xtScancode)
    }

    func sendSingleKey(_ macKeyCode: UInt16) {
        sendKeyCombo([macKeyCode])
    }

    /// Sends a synthetic key press/combination (e.g. Win, Alt+Tab, Alt+F4, F8) with a
    /// brief hold window so retro Windows guests register the scancodes reliably.
    func sendKeyCombo(_ macKeyCodes: [UInt16]) {
        guard isConnected, !macKeyCodes.isEmpty else { return }
        let mapped = macKeyCodes.compactMap { KeyCodeMap.map(macKeyCode: $0) }
        guard !mapped.isEmpty else { return }
        for key in mapped {
            client?.sendKey(down: true, keysym: key.fallbackKeysym, xtScancode: key.xtScancode)
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard let self else { return }
            for key in mapped.reversed() {
                self.client?.sendKey(down: false, keysym: key.fallbackKeysym, xtScancode: key.xtScancode)
            }
        }
    }

    func sendPointer(x: Int, y: Int, buttonMask: UInt8) {
        client?.sendPointer(x: x, y: y, buttonMask: buttonMask)
    }

    func sendRelativePointer(dx: Int, dy: Int, buttonMask: UInt8) {
        client?.sendRelativePointer(dx: dx, dy: dy, buttonMask: buttonMask)
    }

    func requestFitWindowToGuest(native1x: Bool = false) {
        onFitWindowRequested?(native1x)
    }

    func scheduleGuestResize(canvasWidth: Int, canvasHeight: Int) {
        guard dynamicResolution else { return }
        let (evenW, evenH) = RetinaDisplayMath.scaledGuestSize(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            retinaMode: retinaMode,
            backingScale: backingScaleFactor
        )
        if let last = lastRequestedSize, abs(last.0 - evenW) < 4 && abs(last.1 - evenH) < 4 {
            return
        }
        if abs(guestWidth - evenW) < 4 && abs(guestHeight - evenH) < 4 {
            return
        }
        resizeDebounceTask?.cancel()
        resizeDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self, self.isConnected else { return }
            self.lastRequestedSize = (evenW, evenH)
            self.client?.sendSetDesktopSize(width: evenW, height: evenH)
        }
    }

    func requestExactGuestResize(canvasWidth: Int, canvasHeight: Int) {
        let (evenW, evenH) = RetinaDisplayMath.scaledGuestSize(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            retinaMode: retinaMode,
            backingScale: backingScaleFactor
        )
        lastRequestedSize = (evenW, evenH)
        client?.sendSetDesktopSize(width: evenW, height: evenH)
    }

    func sendHostClipboardToGuest() {
        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
            client?.sendClientCutText(str)
        }
    }

    // MARK: - Event Handling (called from RFB background thread)

    private nonisolated func handleRfbEvent(_ event: RfbEvent) {
        switch event {
        case .connected(let width, let height, _):
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.guestWidth = width
                self.guestHeight = height
                self.isConnected = true
                self.statusText = ""
            }

        case .resized(let width, let height):
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.guestWidth = width
                self.guestHeight = height
            }

        case .pointerModeChanged(let isAbsolute):
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAbsolutePointer = isAbsolute
            }

        case .frame(let fb):
            let shouldSchedule: Bool
            frameSlotLock.lock()
            pendingFramebuffer = fb
            if !frameFlushScheduled {
                frameFlushScheduled = true
                shouldSchedule = true
            } else {
                shouldSchedule = false
            }
            frameSlotLock.unlock()

            guard shouldSchedule else { return }
            Task { @MainActor [weak self] in
                self?.drainPendingFrame()
            }

        case .cursorChanged(let cursor):
            let cgImg = cursor.isHidden ? nil : Self.makeCursorCGImage(from: cursor)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let gc = GuestCursor(
                    image: cgImg,
                    width: cursor.width,
                    height: cursor.height,
                    hotX: cursor.hotX,
                    hotY: cursor.hotY,
                    isHidden: cursor.isHidden
                )
                self.latestGuestCursor = gc
                self.onCursorChanged?(gc)
            }

        case .serverClipboard(let text):
            Task { @MainActor in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }

        case .bell:
            Task { @MainActor in
                NSSound.beep()
            }

        case .disconnected(let reason):
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isConnected = false
                self.isMouseCaptured = false
                self.statusText = reason ?? "Display disconnected"
                self.client = nil
            }
        }
    }

    private func drainPendingFrame() {
        frameSlotLock.lock()
        let nextFb = pendingFramebuffer
        pendingFramebuffer = nil
        frameFlushScheduled = false
        frameSlotLock.unlock()

        guard let nextFb, let image = Self.makeCGImage(from: nextFb) else { return }
        if guestWidth != nextFb.width || guestHeight != nextFb.height {
            guestWidth = nextFb.width
            guestHeight = nextFb.height
        }
        latestImage = image
        onFrameImage?(image)

        frameCounter += 1
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - fpsWindowStart
        if elapsed >= 1.0 {
            fps = Int(round(Double(frameCounter) / elapsed))
            frameCounter = 0
            fpsWindowStart = now
        }
    }

    private nonisolated static func makeCGImage(from fb: RfbFramebuffer) -> CGImage? {
        guard fb.width > 0, fb.height > 0, fb.pixels.count >= fb.bytesPerRow * fb.height else {
            return nil
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        guard let provider = CGDataProvider(data: fb.pixels as CFData) else { return nil }
        return CGImage(
            width: fb.width,
            height: fb.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: fb.bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private nonisolated static func makeCursorCGImage(from cursor: RfbCursor) -> CGImage? {
        guard cursor.width > 0,
              cursor.height > 0,
              cursor.pixels.count >= cursor.width * cursor.height * 4 else {
            return nil
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        guard let provider = CGDataProvider(data: cursor.pixels as CFData) else { return nil }
        return CGImage(
            width: cursor.width,
            height: cursor.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: cursor.width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
