import Darwin
import Foundation

extension RfbClient {
    func connectWithRetry(timeoutSeconds: Double) throws -> Int32 {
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

    func connectUnixSocket() throws -> Int32 {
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

    func performHandshake(fd sockFd: Int32) throws -> (Int, Int, String) {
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

    func readByte(fd sockFd: Int32) throws -> UInt8 {
        var b: UInt8 = 0
        while true {
            let n = Darwin.read(sockFd, &b, 1)
            if n == 1 { return b }
            if n < 0 && errno == EINTR { continue }
            throw RfbError.ioClosed
        }
    }

    func readExact(fd sockFd: Int32, into buf: inout [UInt8], count: Int) throws {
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

    func writeAll(fd sockFd: Int32, bytes: [UInt8]) -> Bool {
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
