import Darwin
import Foundation

/// Zero-dependency RFB 3.8 client over local Unix domain socket.
/// Requests 32-bit little-endian BGRA (exact match for macOS CGImage) and supports
/// QEMUExtendedKeyEvent (-258), DesktopSize (-223), ExtendedDesktopSize (-308), and CopyRect (1).
public final class RfbClient: @unchecked Sendable {
    public let socketPath: String
    private let onEvent: @Sendable (RfbEvent) -> Void

    private let stateLock = NSLock()
    private let writeLock = NSLock()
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
            // Prefer CopyRect (1) before Raw (0) so window dragging and scrolling move pixels in 16 bytes
            let encodings: [Int32] = [1, 0, -223, -308, -258, -257, -224]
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

    private func isStopped() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }

    private func connectWithRetry(timeoutSeconds: Double) throws -> Int32 {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var lastErr: Int32 = ENOENT
        while !isStopped() {
            do {
                return try connectUnixSocket()
            } catch RfbError.connectFailed(_, let err) {
                lastErr = err
                if Date() >= deadline {
                    throw RfbError.connectFailed(socketPath, lastErr)
                }
                Thread.sleep(forTimeInterval: 0.12)
            }
        }
        throw RfbError.ioClosed
    }

    private func connectUnixSocket() throws -> Int32 {
        let sockFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sockFd >= 0 else { throw RfbError.connectFailed(socketPath, errno) }

        var nosig: Int32 = 1
        setsockopt(sockFd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
        var rcvBuf: Int32 = 4 * 1024 * 1024
        var sndBuf: Int32 = 1 * 1024 * 1024
        setsockopt(sockFd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(sockFd, SOL_SOCKET, SO_SNDBUF, &sndBuf, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count <= maxLen else {
            Darwin.close(sockFd)
            throw RfbError.socketPathTooLong(socketPath)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<bytes.count { dest[i] = bytes[i] }
            }
        }
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sockFd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard res == 0 else {
            let err = errno
            Darwin.close(sockFd)
            throw RfbError.connectFailed(socketPath, err)
        }
        return sockFd
    }

    private func performHandshake(fd sockFd: Int32) throws -> (Int, Int, String) {
        var verBuf = [UInt8](repeating: 0, count: 12)
        try readExact(fd: sockFd, into: &verBuf, count: 12)
        guard let verStr = String(bytes: verBuf, encoding: .ascii), verStr.hasPrefix("RFB ") else {
            throw RfbError.handshakeFailed("Invalid RFB banner")
        }
        guard writeAll(fd: sockFd, bytes: Array("RFB 003.008\n".utf8)) else { throw RfbError.ioClosed }

        let nSec = Int(try readByte(fd: sockFd))
        guard nSec > 0 else { throw RfbError.handshakeFailed("Server offered no RFB security types") }
        var secTypes = [UInt8](repeating: 0, count: nSec)
        try readExact(fd: sockFd, into: &secTypes, count: nSec)
        guard secTypes.contains(1) else { throw RfbError.handshakeFailed("Server does not allow SecurityType None (1)") }
        guard writeAll(fd: sockFd, bytes: [1]) else { throw RfbError.ioClosed }

        var secRes = [UInt8](repeating: 0, count: 4)
        try readExact(fd: sockFd, into: &secRes, count: 4)
        let status = RfbWire.readU32(secRes, at: 0)
        guard status == 0 else { throw RfbError.handshakeFailed("Security negotiation rejected (\(status))") }

        guard writeAll(fd: sockFd, bytes: [1]) else { throw RfbError.ioClosed }

        var initBuf = [UInt8](repeating: 0, count: 24)
        try readExact(fd: sockFd, into: &initBuf, count: 24)
        let w = Int(RfbWire.readU16(initBuf, at: 0))
        let h = Int(RfbWire.readU16(initBuf, at: 2))
        let nameLen = Int(RfbWire.readU32(initBuf, at: 20))
        var serverName = "QEMU"
        if nameLen > 0 && nameLen <= 4096 {
            var nameBuf = [UInt8](repeating: 0, count: nameLen)
            try readExact(fd: sockFd, into: &nameBuf, count: nameLen)
            if let s = String(bytes: nameBuf, encoding: .utf8) { serverName = s }
        }
        return (w, h, serverName)
    }

    private func readByte(fd sockFd: Int32) throws -> UInt8 {
        var b: UInt8 = 0
        while true {
            let n = Darwin.read(sockFd, &b, 1)
            if n == 1 { return b }
            if n < 0 && errno == EINTR { continue }
            throw RfbError.ioClosed
        }
    }

    private func readExact(fd sockFd: Int32, into buf: inout [UInt8], count: Int) throws {
        var offset = 0
        try buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { throw RfbError.ioClosed }
            while offset < count {
                let n = Darwin.read(sockFd, base.advanced(by: offset), count - offset)
                if n > 0 {
                    offset += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    throw RfbError.ioClosed
                }
            }
        }
    }

    private func writeAll(fd sockFd: Int32, bytes: [UInt8]) -> Bool {
        writeLock.lock()
        defer { writeLock.unlock() }
        return bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var sent = 0
            while sent < bytes.count {
                let n = Darwin.write(sockFd, base.advanced(by: sent), bytes.count - sent)
                if n > 0 {
                    sent += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }
}
