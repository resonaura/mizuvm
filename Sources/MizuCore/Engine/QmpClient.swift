import Darwin
import Foundation

public enum QmpError: Error, LocalizedError, Equatable {
    case socketPathTooLong(String)
    case connectFailed(String, Int32)
    case sendFailed(Int32)
    case readFailed(String)
    case protocolError(String)
    case remoteError(String)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let p): return "QMP socket path exceeds sun_path limit: \(p)"
        case .connectFailed(let p, let code): return "Failed to connect QMP socket \(p) (errno \(code))"
        case .sendFailed(let code): return "Failed sending QMP command (errno \(code))"
        case .readFailed(let msg): return "Failed reading QMP reply: \(msg)"
        case .protocolError(let msg): return "QMP protocol error: \(msg)"
        case .remoteError(let msg): return "QEMU rejected command: \(msg)"
        }
    }
}

public struct QmpClient: Sendable {
    public let socketPath: String
    public let timeoutSeconds: Int

    public init(socketPath: String, timeoutSeconds: Int = 5) {
        self.socketPath = socketPath
        self.timeoutSeconds = timeoutSeconds
    }

    public func execute(command: String, arguments: [String: Any]? = nil) throws -> Any? {
        let fd = try openAndHandshake()
        defer { Darwin.close(fd) }

        var payload: [String: Any] = ["execute": command]
        if let arguments {
            payload["arguments"] = arguments
        }
        try writeJSONLine(fd: fd, object: payload)

        // Read lines until we receive a {"return": ...} or {"error": ...} (skipping async {"event": ...})
        for _ in 0..<64 {
            let line = try readJSONLine(fd: fd)
            if let errorObj = line["error"] as? [String: Any] {
                let desc = (errorObj["desc"] as? String) ?? "\(errorObj)"
                throw QmpError.remoteError(desc)
            }
            if line.keys.contains("return") {
                return line["return"]
            }
        }
        throw QmpError.protocolError("No QMP return received after 64 messages")
    }

    public func powerdown() throws {
        _ = try execute(command: "system_powerdown")
    }

    public func isReachable() -> Bool {
        guard FileManager.default.fileExists(atPath: socketPath) else { return false }
        return (try? execute(command: "query-status")) != nil
    }

    public func reset() throws {
        _ = try execute(command: "system_reset")
    }

    public func quit() throws {
        _ = try execute(command: "quit")
    }

    public func sendCtrlAltDel() throws {
        let keys: [[String: Any]] = [
            ["type": "qcode", "data": "ctrl"],
            ["type": "qcode", "data": "alt"],
            ["type": "qcode", "data": "delete"],
        ]
        _ = try execute(command: "send-key", arguments: ["keys": keys])
    }

    public func screendump(toPPMPath path: String) throws {
        _ = try execute(command: "screendump", arguments: ["filename": path])
    }

    public func changeCD(isoPath: String?) throws {
        if let isoPath, !isoPath.isEmpty {
            do {
                _ = try execute(command: "blockdev-change-medium", arguments: [
                    "id": "cdrom",
                    "filename": isoPath,
                    "format": "raw",
                ])
            } catch {
                // Fallback for older/different blockdev attachment
                _ = try execute(command: "human-monitor-command", arguments: [
                    "command-line": "change cd0 \"\(isoPath)\""
                ])
            }
        } else {
            do {
                _ = try execute(command: "eject", arguments: ["id": "cdrom", "force": true])
            } catch {
                _ = try execute(command: "human-monitor-command", arguments: [
                    "command-line": "eject -f cd0"
                ])
            }
        }
    }

    public func humanMonitorCommand(_ line: String) throws -> String {
        let res = try execute(command: "human-monitor-command", arguments: ["command-line": line])
        return (res as? String) ?? ""
    }

    public func listSnapshots() throws -> [VMSnapshotInfo] {
        let output = try humanMonitorCommand("info snapshots")
        return Self.parseSnapshotsOutput(output)
    }

    public func saveSnapshot(name: String) throws -> String {
        let safe = Self.sanitizeSnapshotTag(name)
        return try humanMonitorCommand("savevm \(safe)")
    }

    public func loadSnapshot(name: String) throws -> String {
        let safe = Self.sanitizeSnapshotTag(name)
        return try humanMonitorCommand("loadvm \(safe)")
    }

    public func deleteSnapshot(name: String) throws -> String {
        let safe = Self.sanitizeSnapshotTag(name)
        return try humanMonitorCommand("delvm \(safe)")
    }

    public static func sanitizeSnapshotTag(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "snap" : cleaned
    }

    public static func parseSnapshotsOutput(_ text: String) -> [VMSnapshotInfo] {
        var result: [VMSnapshotInfo] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let first = line.first, first.isNumber || line.hasPrefix("--") else { continue }
            let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
            // Expected HMP format: ID TAG VM_SIZE UNIT DATE TIME VM_CLOCK...
            guard cols.count >= 6 else { continue }
            let id = cols[0] == "--" ? "snap-\(result.count + 1)" : cols[0]
            let tag = cols[1]
            let vmSize: String
            let dateIdx: Int
            if cols.count >= 7 && (cols[3] == "B" || cols[3] == "KiB" || cols[3] == "MiB" || cols[3] == "GiB") {
                vmSize = "\(cols[2]) \(cols[3])"
                dateIdx = 4
            } else {
                vmSize = cols[2]
                dateIdx = 3
            }
            let date = cols.count > dateIdx + 1 ? "\(cols[dateIdx]) \(cols[dateIdx + 1])" : (cols.indices.contains(dateIdx) ? cols[dateIdx] : "")
            let clock = cols.count > dateIdx + 2 ? cols[dateIdx + 2] : ""
            result.append(VMSnapshotInfo(id: id, tag: tag, vmSize: vmSize, date: date, clock: clock))
        }
        return result
    }

    // MARK: - Low-level Unix Socket Framing

    private func openAndHandshake() throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw QmpError.connectFailed(socketPath, errno) }

        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            Darwin.close(fd)
            throw QmpError.socketPathTooLong(socketPath)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard res == 0 else {
            let err = errno
            Darwin.close(fd)
            throw QmpError.connectFailed(socketPath, err)
        }

        // 1. Read greeting: {"QMP": {...}}
        let greeting = try readJSONLine(fd: fd)
        guard greeting["QMP"] != nil else {
            Darwin.close(fd)
            throw QmpError.protocolError("Unexpected greeting: \(greeting)")
        }

        // 2. Negotiate capabilities
        try writeJSONLine(fd: fd, object: ["execute": "qmp_capabilities"])
        let ack = try readJSONLine(fd: fd)
        if let errObj = ack["error"] as? [String: Any] {
            Darwin.close(fd)
            throw QmpError.remoteError((errObj["desc"] as? String) ?? "\(errObj)")
        }
        return fd
    }

    private func writeJSONLine(fd: Int32, object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [])
        data.append(0x0A) // '\n'
        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let n = Darwin.write(fd, base.advanced(by: sent), data.count - sent)
                if n <= 0 {
                    throw QmpError.sendFailed(errno)
                }
                sent += n
            }
        }
    }

    private func readJSONLine(fd: Int32) throws -> [String: Any] {
        var buf = Data()
        var byte: UInt8 = 0
        while true {
            let n = Darwin.read(fd, &byte, 1)
            if n < 0 {
                throw QmpError.readFailed("errno \(errno)")
            }
            if n == 0 {
                if buf.isEmpty {
                    throw QmpError.readFailed("EOF")
                }
                break
            }
            if byte == 0x0A {
                break
            }
            if byte != 0x0D {
                buf.append(byte)
            }
            if buf.count > 1_048_576 {
                throw QmpError.protocolError("QMP line exceeded 1 MiB")
            }
        }
        guard let obj = try JSONSerialization.jsonObject(with: buf, options: []) as? [String: Any] else {
            throw QmpError.protocolError("QMP message was not a JSON object")
        }
        return obj
    }
}
