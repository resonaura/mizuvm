import Darwin
import Foundation
import XCTest
@testable import MizuCore

final class QmpClientTests: XCTestCase {
    func testParsesSnapshots() {
        let sample = """
        List of snapshots present on all disks:
        ID        TAG               VM SIZE                DATE     VM CLOCK     ICOUNT
        --        clean-aero       142 MiB 2026-12-09 16:00:12 00:04:19.120
        1         before-dx        76.3 MiB 2026-12-08 23:01:05 00:01:02.000
        """
        let snaps = QmpClient.parseSnapshotsOutput(sample)
        XCTAssertEqual(snaps.count, 2)
        XCTAssertEqual(snaps[0].tag, "clean-aero")
        XCTAssertEqual(snaps[0].vmSize, "142 MiB")
        XCTAssertEqual(snaps[1].id, "1")
        XCTAssertEqual(snaps[1].tag, "before-dx")
        XCTAssertEqual(snaps[1].vmSize, "76.3 MiB")
        XCTAssertEqual(snaps[1].date, "2026-12-08 23:01:05")
    }

    func testRealUnixSocketHandshake() async throws {
        let sockPath = "/tmp/mizuvm-qmp-test-\(getpid()).sock"
        try? FileManager.default.removeItem(atPath: sockPath)
        defer { try? FileManager.default.removeItem(atPath: sockPath) }

        let serverFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFd, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(sockPath.utf8CString)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: bytes.count) { dest in
                for i in 0..<bytes.count { dest[i] = bytes[i] }
            }
        }
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bindRes, 0)
        XCTAssertEqual(Darwin.listen(serverFd, 1), 0)

        let serverTask = Task.detached { () -> [String] in
            defer { Darwin.close(serverFd) }
            let clientFd = Darwin.accept(serverFd, nil, nil)
            guard clientFd >= 0 else { return [] }
            defer { Darwin.close(clientFd) }

            let greeting = "{\"QMP\": {\"version\": {\"qemu\": {\"major\": 9}}}}\n"
            _ = greeting.withCString { Darwin.write(clientFd, $0, strlen($0)) }

            var received: [String] = []
            for _ in 0..<2 {
                var line = Data()
                var b: UInt8 = 0
                while Darwin.read(clientFd, &b, 1) == 1 {
                    if b == 0x0A { break }
                    line.append(b)
                }
                if let s = String(data: line, encoding: .utf8) {
                    received.append(s)
                }
                let reply = "{\"return\": {}}\n"
                _ = reply.withCString { Darwin.write(clientFd, $0, strlen($0)) }
            }
            return received
        }

        let client = QmpClient(socketPath: sockPath, timeoutSeconds: 3)
        try client.powerdown()

        let seen = await serverTask.value
        XCTAssertEqual(seen.count, 2)
        XCTAssertTrue(seen[0].contains("qmp_capabilities"))
        XCTAssertTrue(seen[1].contains("system_powerdown"))
    }
}
