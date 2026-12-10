import Darwin
import Foundation

/// Zero-dependency RFB 3.8 client over local Unix domain socket.
/// Requests 32-bit little-endian BGRA (exact match for macOS CGImage) and supports
/// QEMUExtendedKeyEvent (-258), DesktopSize (-223), ExtendedDesktopSize (-308), and CopyRect (1).
public final class RfbClient: @unchecked Sendable {
    public let socketPath: String
    private let onEvent: @Sendable (RfbEvent) -> Void

    private let stateLock = NSLock()
    let writeLock = NSLock()
    private var fd: Int32 = -1
    private var stopped = false
    private var supportsExtendedKeyEvent = false
    private var supportsExtendedDesktopSize = false
    private var supportsPointerTypeChange = false
    private var serverAbsolutePointer = true
    private var desktopWidth = 0
    private var desktopHeight = 0
    private var readerThread: Thread?

    public init(socketPath: String, onEvent: @escaping @Sendable (RfbEvent) -> Void) {
        self.socketPath = socketPath
        self.onEvent = onEvent
    }

    public func start(retrySeconds: Double = 12.0) {
        stateLock.lock()
        guard !stopped, readerThread == nil else {
            stateLock.unlock()
            return
        }
        let thread = Thread { [weak self] in
            self?.runLoop(retrySeconds: retrySeconds)
        }
        thread.name = "MizuVM.RfbClient"
        thread.qualityOfService = .userInteractive
        readerThread = thread
        stateLock.unlock()
        thread.start()
    }

    public func stop() {
        stateLock.lock()
        stopped = true
        let curFd = fd
        fd = -1
        stateLock.unlock()
        if curFd >= 0 {
            Darwin.shutdown(curFd, SHUT_RDWR)
            Darwin.close(curFd)
        }
    }

    public var currentSize: (width: Int, height: Int) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (desktopWidth, desktopHeight)
    }

    public var canResizeGuest: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return supportsExtendedDesktopSize
    }

    // MARK: - Client-to-Server Input

    public func sendKey(down: Bool, keysym: UInt32, xtScancode: UInt32) {
        stateLock.lock()
        let curFd = fd
        let ext = supportsExtendedKeyEvent
        stateLock.unlock()
        guard curFd >= 0 else { return }

        let packet: [UInt8]
        if ext && xtScancode != 0 {
            packet = RfbWire.encodeQemuExtendedKeyEvent(down: down, keysym: keysym, xtScancode: xtScancode)
        } else if keysym != 0 {
            packet = RfbWire.encodeKeyEvent(down: down, keysym: keysym)
        } else {
            return
        }
        _ = writeAll(fd: curFd, bytes: packet)
    }

    public func sendPointer(x: Int, y: Int, buttonMask: UInt8) {
        stateLock.lock()
        let curFd = fd
        let w = desktopWidth
        let h = desktopHeight
        stateLock.unlock()
        guard curFd >= 0, w > 0, h > 0 else { return }

        let cx = UInt16(clamping: max(0, min(w - 1, x)))
        let cy = UInt16(clamping: max(0, min(h - 1, y)))
        _ = writeAll(fd: curFd, bytes: RfbWire.encodePointerEvent(x: cx, y: cy, buttonMask: buttonMask))
    }

    /// Sends a relative motion delta using QEMU's `-257` pointer-type-change protocol (`0x7FFF + delta`).
    public func sendRelativePointer(dx: Int, dy: Int, buttonMask: UInt8) {
        stateLock.lock()
        let curFd = fd
        let supportsRel = supportsPointerTypeChange
        let w = desktopWidth
        let h = desktopHeight
        stateLock.unlock()
        guard curFd >= 0 else { return }

        if supportsRel {
            _ = writeAll(fd: curFd, bytes: RfbWire.encodeRelativePointerEvent(dx: dx, dy: dy, buttonMask: buttonMask))
        } else if w > 0, h > 0 {
            let cx = UInt16(clamping: max(0, min(w - 1, w / 2 + dx)))
            let cy = UInt16(clamping: max(0, min(h - 1, h / 2 + dy)))
            _ = writeAll(fd: curFd, bytes: RfbWire.encodePointerEvent(x: cx, y: cy, buttonMask: buttonMask))
        }
    }

    public func sendSetDesktopSize(width: Int, height: Int) {
        stateLock.lock()
        let curFd = fd
        let ext = supportsExtendedDesktopSize
        stateLock.unlock()
        guard curFd >= 0, ext else { return }
        let clampedW = UInt16(clamping: max(640, min(4096, width)))
        let clampedH = UInt16(clamping: max(480, min(4096, height)))
        _ = writeAll(fd: curFd, bytes: RfbWire.encodeSetDesktopSize(width: clampedW, height: clampedH))
    }

    public func sendClientCutText(_ text: String) {
        stateLock.lock()
        let curFd = fd
        stateLock.unlock()
        guard curFd >= 0 else { return }
        let raw = Data(text.utf8)
        var packet: [UInt8] = [6, 0, 0, 0]
        RfbWire.appendU32(&packet, UInt32(raw.count))
        packet.append(contentsOf: raw)
        _ = writeAll(fd: curFd, bytes: packet)
    }

    // MARK: - Reader Loop

    private func runLoop(retrySeconds: Double) {
        var disconnectReason: String?
        do {
            let sockFd = try connectWithRetry(timeoutSeconds: retrySeconds)
            stateLock.lock()
            if stopped {
                stateLock.unlock()
                Darwin.close(sockFd)
                return
            }
            fd = sockFd
            stateLock.unlock()

            let (initW, initH, serverName) = try performHandshake(fd: sockFd)
            var fbWidth = max(1, initW)
            var fbHeight = max(1, initH)
            var framebuffer = [UInt8](repeating: 0, count: fbWidth * fbHeight * 4)

            stateLock.lock()
            desktopWidth = fbWidth
            desktopHeight = fbHeight
            stateLock.unlock()

            guard writeAll(fd: sockFd, bytes: RfbWire.encodeSetPixelFormatBGRA32()) else {
                throw RfbError.ioClosed
            }
            // Prefer CopyRect (1) before Raw (0), and advertise AlphaCursor (-314) / RichCursor (-239)
            // so hardware cursors (e.g. VMware SVGA 3D WDDM on Vista/Win7) remain visible.
            let encodings: [Int32] = [1, 0, -223, -308, -258, -257, -314, -239, -224]
            guard writeAll(fd: sockFd, bytes: RfbWire.encodeSetEncodings(encodings)) else {
                throw RfbError.ioClosed
            }

            onEvent(.connected(width: fbWidth, height: fbHeight, serverName: serverName))

            guard writeAll(
                fd: sockFd,
                bytes: RfbWire.encodeFramebufferUpdateRequest(
                    incremental: false,
                    x: 0, y: 0,
                    width: UInt16(clamping: fbWidth),
                    height: UInt16(clamping: fbHeight)
                )
            ) else {
                throw RfbError.ioClosed
            }

            var scratch = [UInt8]()
            var header = [UInt8](repeating: 0, count: 16)

            while !isStopped() {
                let msgType = try readByte(fd: sockFd)
                switch msgType {
                case 0:
                    try handleFramebufferUpdate(
                        fd: sockFd,
                        header: &header,
                        scratch: &scratch,
                        framebuffer: &framebuffer,
                        fbWidth: &fbWidth,
                        fbHeight: &fbHeight
                    )
                case 1:
                    try readExact(fd: sockFd, into: &header, count: 5)
                    let skipLen = Int(RfbWire.readU16(header, at: 3)) * 6
                    if skipLen > 0 {
                        if scratch.count < skipLen { scratch = [UInt8](repeating: 0, count: skipLen) }
                        try readExact(fd: sockFd, into: &scratch, count: skipLen)
                    }
                case 2:
                    onEvent(.bell)
                case 3:
                    try readExact(fd: sockFd, into: &header, count: 7)
                    let len = Int(RfbWire.readU32(header, at: 3))
                    if len > 0 && len <= 4_194_304 {
                        if scratch.count < len { scratch = [UInt8](repeating: 0, count: len) }
                        try readExact(fd: sockFd, into: &scratch, count: len)
                        if let text = String(bytes: scratch[0..<len], encoding: .utf8)
                            ?? String(bytes: scratch[0..<len], encoding: .isoLatin1) {
                            onEvent(.serverClipboard(text))
                        }
                    }
                default:
                    throw RfbError.handshakeFailed("Unknown RFB server message type \(msgType)")
                }
            }
        } catch {
            if !isStopped() {
                disconnectReason = error.localizedDescription
            }
        }

        stateLock.lock()
        let curFd = fd
        fd = -1
        stateLock.unlock()
        if curFd >= 0 {
            Darwin.close(curFd)
        }
        onEvent(.disconnected(reason: disconnectReason))
    }

    private func handleFramebufferUpdate(
        fd sockFd: Int32,
        header: inout [UInt8],
        scratch: inout [UInt8],
        framebuffer: inout [UInt8],
        fbWidth: inout Int,
        fbHeight: inout Int
    ) throws {
        try readExact(fd: sockFd, into: &header, count: 3)
        let numRects = Int(RfbWire.readU16(header, at: 1))
        var pixelsDirty = false
        var needsFullRefresh = false

        for _ in 0..<numRects {
            try readExact(fd: sockFd, into: &header, count: 12)
            let rx = Int(RfbWire.readU16(header, at: 0))
            let ry = Int(RfbWire.readU16(header, at: 2))
            let rw = Int(RfbWire.readU16(header, at: 4))
            let rh = Int(RfbWire.readU16(header, at: 6))
            let enc = Int32(bitPattern: RfbWire.readU32(header, at: 8))

            if enc == -224 {
                break
            } else if enc == -258 {
                stateLock.lock()
                supportsExtendedKeyEvent = true
                stateLock.unlock()
            } else if enc == -257 {
                let isAbs = (rx != 0)
                stateLock.lock()
                supportsPointerTypeChange = true
                serverAbsolutePointer = isAbs
                stateLock.unlock()
                onEvent(.pointerModeChanged(isAbsolute: isAbs))
            } else if enc == -223 {
                resizeBuffer(newW: max(1, rw), newH: max(1, rh), framebuffer: &framebuffer, fbWidth: &fbWidth, fbHeight: &fbHeight)
                needsFullRefresh = true
            } else if enc == -308 {
                try readExact(fd: sockFd, into: &header, count: 4)
                let numScreens = Int(header[0])
                if numScreens > 0 {
                    let skipCount = numScreens * 16
                    if scratch.count < skipCount { scratch = [UInt8](repeating: 0, count: skipCount) }
                    try readExact(fd: sockFd, into: &scratch, count: skipCount)
                }
                stateLock.lock()
                supportsExtendedDesktopSize = true
                stateLock.unlock()
                if max(1, rw) != fbWidth || max(1, rh) != fbHeight {
                    resizeBuffer(newW: max(1, rw), newH: max(1, rh), framebuffer: &framebuffer, fbWidth: &fbWidth, fbHeight: &fbHeight)
                    needsFullRefresh = true
                }
            } else if enc == -314 {
                try readExact(fd: sockFd, into: &header, count: 4)
                let subencoding = Int32(bitPattern: RfbWire.readU32(header, at: 0))
                if rw > 0 && rh > 0 && rw <= 512 && rh <= 512 {
                    guard subencoding == 0 else {
                        throw RfbError.handshakeFailed("Unsupported AlphaCursor subencoding \(subencoding)")
                    }
                    let byteCount = rw * rh * 4
                    if scratch.count < byteCount { scratch = [UInt8](repeating: 0, count: byteCount) }
                    try readExact(fd: sockFd, into: &scratch, count: byteCount)
                    let decoded = RfbWire.decodeAlphaCursorBGRA(scratch, width: rw, height: rh)
                    onEvent(.cursorChanged(RfbCursor(
                        width: rw,
                        height: rh,
                        hotX: min(max(0, rx), rw - 1),
                        hotY: min(max(0, ry), rh - 1),
                        pixels: decoded.pixels,
                        isHidden: decoded.isHidden
                    )))
                } else {
                    onEvent(.cursorChanged(RfbCursor(width: 0, height: 0, hotX: 0, hotY: 0, pixels: Data(), isHidden: true)))
                }
            } else if enc == -239 {
                if rw > 0 && rh > 0 && rw <= 512 && rh <= 512 {
                    let pixelCount = rw * rh * 4
                    let maskCount = ((rw + 7) / 8) * rh
                    if scratch.count < pixelCount { scratch = [UInt8](repeating: 0, count: pixelCount) }
                    try readExact(fd: sockFd, into: &scratch, count: pixelCount)
                    var maskBuf = [UInt8](repeating: 0, count: maskCount)
                    if maskCount > 0 {
                        try readExact(fd: sockFd, into: &maskBuf, count: maskCount)
                    }
                    let decoded = RfbWire.decodeRichCursorBGRA(pixels: scratch, mask: maskBuf, width: rw, height: rh)
                    onEvent(.cursorChanged(RfbCursor(
                        width: rw,
                        height: rh,
                        hotX: min(max(0, rx), rw - 1),
                        hotY: min(max(0, ry), rh - 1),
                        pixels: decoded.pixels,
                        isHidden: decoded.isHidden
                    )))
                } else {
                    onEvent(.cursorChanged(RfbCursor(width: 0, height: 0, hotX: 0, hotY: 0, pixels: Data(), isHidden: true)))
                }
            } else if enc == 0 {
                let byteCount = rw * rh * 4
                if byteCount > 0 {
                    if scratch.count < byteCount { scratch = [UInt8](repeating: 0, count: byteCount) }
                    try readExact(fd: sockFd, into: &scratch, count: byteCount)
                    RfbWire.blitRaw(src: scratch, dst: &framebuffer, fbWidth: fbWidth, fbHeight: fbHeight, rx: rx, ry: ry, rw: rw, rh: rh)
                    pixelsDirty = true
                }
            } else if enc == 1 {
                try readExact(fd: sockFd, into: &header, count: 4)
                let srcX = Int(RfbWire.readU16(header, at: 0))
                let srcY = Int(RfbWire.readU16(header, at: 2))
                RfbWire.copyRect(buf: &framebuffer, fbWidth: fbWidth, fbHeight: fbHeight, srcX: srcX, srcY: srcY, dstX: rx, dstY: ry, rw: rw, rh: rh)
                pixelsDirty = true
            } else {
                throw RfbError.handshakeFailed("Unsupported RFB encoding \(enc)")
            }
        }

        if pixelsDirty {
            onEvent(.frame(RfbFramebuffer(
                width: fbWidth,
                height: fbHeight,
                bytesPerRow: fbWidth * 4,
                pixels: Data(framebuffer)
            )))
        }

        let req = RfbWire.encodeFramebufferUpdateRequest(
            incremental: !needsFullRefresh,
            x: 0, y: 0,
            width: UInt16(clamping: fbWidth),
            height: UInt16(clamping: fbHeight)
        )
        if !writeAll(fd: sockFd, bytes: req) {
            throw RfbError.ioClosed
        }
    }

    private func resizeBuffer(newW: Int, newH: Int, framebuffer: inout [UInt8], fbWidth: inout Int, fbHeight: inout Int) {
        fbWidth = newW
        fbHeight = newH
        framebuffer = [UInt8](repeating: 0, count: fbWidth * fbHeight * 4)
        stateLock.lock()
        desktopWidth = fbWidth
        desktopHeight = fbHeight
        stateLock.unlock()
        onEvent(.resized(width: fbWidth, height: fbHeight))
    }

    // MARK: - Socket & Handshake Helpers

    func isStopped() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }
}
