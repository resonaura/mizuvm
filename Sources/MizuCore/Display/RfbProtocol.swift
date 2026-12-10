import Foundation

public struct RfbFramebuffer: Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixels: Data

    public init(width: Int, height: Int, bytesPerRow: Int, pixels: Data) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }
}

public struct RfbCursor: Sendable {
    public let width: Int
    public let height: Int
    public let hotX: Int
    public let hotY: Int
    /// Premultiplied 32-bit BGRA pixels (little-endian `0xAARRGGBB`: `[B, G, R, A]`), empty when hidden.
    public let pixels: Data
    public let isHidden: Bool

    public init(width: Int, height: Int, hotX: Int, hotY: Int, pixels: Data, isHidden: Bool) {
        self.width = width
        self.height = height
        self.hotX = hotX
        self.hotY = hotY
        self.pixels = pixels
        self.isHidden = isHidden
    }
}

public enum RfbEvent: Sendable {
    case connected(width: Int, height: Int, serverName: String)
    case frame(RfbFramebuffer)
    case cursorChanged(RfbCursor)
    case resized(width: Int, height: Int)
    case pointerModeChanged(isAbsolute: Bool)
    case serverClipboard(String)
    case bell
    case disconnected(reason: String?)
}

public enum RfbError: Error, LocalizedError, Equatable {
    case socketPathTooLong(String)
    case connectFailed(String, Int32)
    case handshakeFailed(String)
    case ioClosed

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let p): return "VNC socket path too long: \(p)"
        case .connectFailed(let p, let err): return "Could not connect to VNC socket \(p) (errno \(err))"
        case .handshakeFailed(let msg): return "RFB handshake failed: \(msg)"
        case .ioClosed: return "RFB connection closed"
        }
    }
}

public enum RfbWire {
    public static func encodeSetPixelFormatBGRA32() -> [UInt8] {
        // msg 0, 3 pad bytes, 16-byte PIXEL_FORMAT:
        // bpp=32, depth=24, bigEndian=0, trueColor=1, rMax=255, gMax=255, bMax=255, rShift=16, gShift=8, bShift=0, 3 pad
        [
            0, 0, 0, 0,
            32, 24, 0, 1,
            0, 255, 0, 255, 0, 255,
            16, 8, 0,
            0, 0, 0,
        ]
    }

    public static func encodeSetEncodings(_ encodings: [Int32]) -> [UInt8] {
        var out: [UInt8] = [2, 0, UInt8((encodings.count >> 8) & 0xFF), UInt8(encodings.count & 0xFF)]
        out.reserveCapacity(4 + encodings.count * 4)
        for enc in encodings {
            let u = UInt32(bitPattern: enc)
            out.append(UInt8((u >> 24) & 0xFF))
            out.append(UInt8((u >> 16) & 0xFF))
            out.append(UInt8((u >> 8) & 0xFF))
            out.append(UInt8(u & 0xFF))
        }
        return out
    }

    public static func encodeFramebufferUpdateRequest(
        incremental: Bool,
        x: UInt16,
        y: UInt16,
        width: UInt16,
        height: UInt16
    ) -> [UInt8] {
        [
            3, incremental ? 1 : 0,
            UInt8(x >> 8), UInt8(x & 0xFF),
            UInt8(y >> 8), UInt8(y & 0xFF),
            UInt8(width >> 8), UInt8(width & 0xFF),
            UInt8(height >> 8), UInt8(height & 0xFF),
        ]
    }

    public static func encodeKeyEvent(down: Bool, keysym: UInt32) -> [UInt8] {
        [
            4, down ? 1 : 0, 0, 0,
            UInt8((keysym >> 24) & 0xFF),
            UInt8((keysym >> 16) & 0xFF),
            UInt8((keysym >> 8) & 0xFF),
            UInt8(keysym & 0xFF),
        ]
    }

    public static func encodeQemuExtendedKeyEvent(down: Bool, keysym: UInt32, xtScancode: UInt32) -> [UInt8] {
        let downFlag: UInt16 = down ? 1 : 0
        return [
            255, 0,
            UInt8(downFlag >> 8), UInt8(downFlag & 0xFF),
            UInt8((keysym >> 24) & 0xFF),
            UInt8((keysym >> 16) & 0xFF),
            UInt8((keysym >> 8) & 0xFF),
            UInt8(keysym & 0xFF),
            UInt8((xtScancode >> 24) & 0xFF),
            UInt8((xtScancode >> 16) & 0xFF),
            UInt8((xtScancode >> 8) & 0xFF),
            UInt8(xtScancode & 0xFF),
        ]
    }

    public static func encodePointerEvent(x: UInt16, y: UInt16, buttonMask: UInt8) -> [UInt8] {
        [
            5, buttonMask,
            UInt8(x >> 8), UInt8(x & 0xFF),
            UInt8(y >> 8), UInt8(y & 0xFF),
        ]
    }

    /// Encodes a QEMU RFB `-257` (`VNC_ENCODING_POINTER_TYPE_CHANGE`) relative pointer delta
    /// using QEMU's `0x7FFF` origin offset (`ui/vnc.c`: `x - 0x7FFF`, `y - 0x7FFF`).
    public static func encodeRelativePointerEvent(dx: Int, dy: Int, buttonMask: UInt8) -> [UInt8] {
        let clampedDx = max(-0x7FFE, min(0x7FFF, dx))
        let clampedDy = max(-0x7FFE, min(0x7FFF, dy))
        let px = UInt16(clamping: 0x7FFF + clampedDx)
        let py = UInt16(clamping: 0x7FFF + clampedDy)
        return encodePointerEvent(x: px, y: py, buttonMask: buttonMask)
    }

    public static func encodeSetDesktopSize(width: UInt16, height: UInt16) -> [UInt8] {
        // msg 251, pad 0, desktopW, desktopH, numScreens=1, pad 0, screen{id=0, x=0, y=0, w, h, flags=0}
        [
            251, 0,
            UInt8(width >> 8), UInt8(width & 0xFF),
            UInt8(height >> 8), UInt8(height & 0xFF),
            1, 0,
            0, 0, 0, 0,
            0, 0,
            0, 0,
            UInt8(width >> 8), UInt8(width & 0xFF),
            UInt8(height >> 8), UInt8(height & 0xFF),
            0, 0, 0, 0,
        ]
    }

    public static func readU16(_ buf: [UInt8], at i: Int) -> UInt16 {
        (UInt16(buf[i]) << 8) | UInt16(buf[i + 1])
    }

    public static func readU32(_ buf: [UInt8], at i: Int) -> UInt32 {
        (UInt32(buf[i]) << 24) | (UInt32(buf[i + 1]) << 16) | (UInt32(buf[i + 2]) << 8) | UInt32(buf[i + 3])
    }

    public static func appendU32(_ buf: inout [UInt8], _ v: UInt32) {
        buf.append(UInt8((v >> 24) & 0xFF))
        buf.append(UInt8((v >> 16) & 0xFF))
        buf.append(UInt8((v >> 8) & 0xFF))
        buf.append(UInt8(v & 0xFF))
    }

    public static func blitRaw(
        src: [UInt8],
        dst: inout [UInt8],
        fbWidth: Int,
        fbHeight: Int,
        rx: Int,
        ry: Int,
        rw: Int,
        rh: Int
    ) {
        guard rw > 0, rh > 0, rx >= 0, ry >= 0 else { return }
        let clampedW = min(rw, fbWidth - rx)
        let clampedH = min(rh, fbHeight - ry)
        guard clampedW > 0, clampedH > 0 else { return }
        let srcStride = rw * 4
        let dstStride = fbWidth * 4
        let copyBytes = clampedW * 4

        src.withUnsafeBytes { srcRaw in
            dst.withUnsafeMutableBytes { dstRaw in
                guard let sBase = srcRaw.baseAddress, let dBase = dstRaw.baseAddress else { return }
                for row in 0..<clampedH {
                    let sPtr = sBase.advanced(by: row * srcStride)
                    let dPtr = dBase.advanced(by: (ry + row) * dstStride + rx * 4)
                    memcpy(dPtr, sPtr, copyBytes)
                }
            }
        }
    }

    public static func copyRect(
        buf: inout [UInt8],
        fbWidth: Int,
        fbHeight: Int,
        srcX: Int,
        srcY: Int,
        dstX: Int,
        dstY: Int,
        rw: Int,
        rh: Int
    ) {
        guard rw > 0, rh > 0, srcX >= 0, srcY >= 0, dstX >= 0, dstY >= 0 else { return }
        let clampedW = min(rw, min(fbWidth - srcX, fbWidth - dstX))
        let clampedH = min(rh, min(fbHeight - srcY, fbHeight - dstY))
        guard clampedW > 0, clampedH > 0 else { return }
        let rowStride = fbWidth * 4
        let copyBytes = clampedW * 4

        buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            if dstY > srcY {
                for row in Swift.stride(from: clampedH - 1, through: 0, by: -1) {
                    let sPtr = base.advanced(by: (srcY + row) * rowStride + srcX * 4)
                    let dPtr = base.advanced(by: (dstY + row) * rowStride + dstX * 4)
                    memmove(dPtr, sPtr, copyBytes)
                }
            } else {
                for row in 0..<clampedH {
                    let sPtr = base.advanced(by: (srcY + row) * rowStride + srcX * 4)
                    let dPtr = base.advanced(by: (dstY + row) * rowStride + dstX * 4)
                    memmove(dPtr, sPtr, copyBytes)
                }
            }
        }
    }

    /// Converts QEMU `VNC_ENCODING_ALPHA_CURSOR` (`-314`) raw little-endian ARGB pixels `[B, G, R, A]`
    /// into premultiplied BGRA bytes suitable for `CGImage` (`premultipliedFirst | byteOrder32Little`).
    public static func decodeAlphaCursorBGRA(_ raw: [UInt8], width: Int, height: Int) -> (pixels: Data, isHidden: Bool) {
        let pixelCount = max(0, width) * max(0, height)
        let byteCount = pixelCount * 4
        guard pixelCount > 0, raw.count >= byteCount else {
            return (Data(), true)
        }
        var out = [UInt8](repeating: 0, count: byteCount)
        var hasVisiblePixel = false
        for i in stride(from: 0, to: byteCount, by: 4) {
            let a = Int(raw[i + 3])
            if a == 255 {
                out[i] = raw[i]
                out[i + 1] = raw[i + 1]
                out[i + 2] = raw[i + 2]
                out[i + 3] = 255
                hasVisiblePixel = true
            } else if a > 0 {
                out[i] = UInt8((Int(raw[i]) * a + 127) / 255)
                out[i + 1] = UInt8((Int(raw[i + 1]) * a + 127) / 255)
                out[i + 2] = UInt8((Int(raw[i + 2]) * a + 127) / 255)
                out[i + 3] = UInt8(a)
                hasVisiblePixel = true
            }
        }
        return (Data(out), !hasVisiblePixel)
    }

    /// Converts RFB `RichCursor` (`-239`) BGRA pixels + 1-bit MSB-first row bitmask
    /// into premultiplied BGRA bytes.
    public static func decodeRichCursorBGRA(
        pixels: [UInt8],
        mask: [UInt8],
        width: Int,
        height: Int
    ) -> (pixels: Data, isHidden: Bool) {
        let w = max(0, width)
        let h = max(0, height)
        let byteCount = w * h * 4
        let maskStride = (w + 7) / 8
        guard w > 0, h > 0, pixels.count >= byteCount, mask.count >= maskStride * h else {
            return (Data(), true)
        }
        var out = [UInt8](repeating: 0, count: byteCount)
        var hasVisiblePixel = false
        for y in 0..<h {
            let maskRow = y * maskStride
            let pxRow = y * w * 4
            for x in 0..<w {
                let mByte = mask[maskRow + (x >> 3)]
                let visible = ((mByte >> (7 - (x & 7))) & 1) != 0
                if visible {
                    let idx = pxRow + x * 4
                    out[idx] = pixels[idx]
                    out[idx + 1] = pixels[idx + 1]
                    out[idx + 2] = pixels[idx + 2]
                    out[idx + 3] = 255
                    hasVisiblePixel = true
                }
            }
        }
        return (Data(out), !hasVisiblePixel)
    }
}
