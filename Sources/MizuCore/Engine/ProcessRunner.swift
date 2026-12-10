import Darwin
import Foundation

public struct RunningQemuMatch: Equatable, Sendable {
    public let pid: Int32
    public let qmpSocketPath: String?
    public let vncSocketPath: String?

    public var hasLiveControl: Bool {
        qmpSocketPath != nil || vncSocketPath != nil
    }

    public init(pid: Int32, qmpSocketPath: String?, vncSocketPath: String?) {
        self.pid = pid
        self.qmpSocketPath = qmpSocketPath
        self.vncSocketPath = vncSocketPath
    }
}

public enum ProcessRunnerError: Error, LocalizedError, Equatable {
    case alreadyRunningElsewhere(pid: Int32)

    public var errorDescription: String? {
        switch self {
        case .alreadyRunningElsewhere(let pid):
            return "Another QEMU process (PID \(pid)) is already using this virtual machine's disk or control socket."
        }
    }
}

public struct ProcessEvent: Sendable {
    public enum Kind: Sendable {
        case started(pid: Int32, qmpSocketPath: String?, vncSocketPath: String?, reattached: Bool)
        case logLine(String)
        case exited(status: Int32)
    }

    public let vmId: UUID
    public let kind: Kind

    public init(vmId: UUID, kind: Kind) {
        self.vmId = vmId
        self.kind = kind
    }
}

public actor ProcessRunner {
    private struct ActiveProcess {
        let pid: Int32
        let process: Process?
        let caffeinate: Process?
        let qmpSocketPath: String?
        let vncSocketPath: String?
        let pipe: Pipe?
        let monitorTask: Task<Void, Never>?
    }

    private struct SyncEntry {
        let pid: Int32
        let caffeinatePid: Int32?
        let qmpSocketPath: String?
        let vncSocketPath: String?
    }

    private var active: [UUID: ActiveProcess] = [:]
    private let syncLock = NSLock()
    private nonisolated(unsafe) var syncEntries: [UUID: SyncEntry] = [:]
    private let onEvent: @Sendable (ProcessEvent) -> Void

    public init(onEvent: @escaping @Sendable (ProcessEvent) -> Void) {
        self.onEvent = onEvent
    }

    public func isRunning(_ vmId: UUID) -> Bool {
        guard let entry = active[vmId] else { return false }
        if let proc = entry.process {
            return proc.isRunning
        }
        return Darwin.kill(entry.pid, 0) == 0
    }

    public func qmpSocketPath(for vmId: UUID) -> String? {
        active[vmId]?.qmpSocketPath
    }

    public func start(vmId: UUID, spec: QemuLaunchSpec, diskPath: String? = nil) throws {
        if isRunning(vmId) {
            return
        }

        // Never destroy sockets belonging to a live orphaned QEMU session!
        if let existing = Self.findRunningQemu(
            diskPath: diskPath ?? "",
            qmpSocketPath: spec.qmpSocketPath,
            vncSocketPath: spec.vncSocketPath ?? ""
        ) {
            throw ProcessRunnerError.alreadyRunningElsewhere(pid: existing.pid)
        }

        // Safe to remove dead stale sockets now that we verified no live QEMU owns them
        try? FileManager.default.removeItem(atPath: spec.qmpSocketPath)
        if let vnc = spec.vncSocketPath {
            try? FileManager.default.removeItem(atPath: vnc)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: spec.executablePath)
        proc.arguments = spec.arguments
        proc.environment = spec.environment

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        let callback = onEvent
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                for line in text.split(whereSeparator: \.isNewline) {
                    callback(ProcessEvent(vmId: vmId, kind: .logLine(String(line))))
                }
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            pipe.fileHandleForReading.readabilityHandler = nil
            let code = terminated.terminationStatus
            let exitedPid = terminated.processIdentifier
            Task {
                await self?.handleExit(vmId: vmId, pid: exitedPid, status: code)
            }
        }

        try proc.run()
        let pid = proc.processIdentifier

        var caff: Process?
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/caffeinate") {
            let c = Process()
            c.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
            c.arguments = ["-i", "-m", "-w", "\(pid)"]
            try? c.run()
            caff = c
        }

        active[vmId] = ActiveProcess(
            pid: pid,
            process: proc,
            caffeinate: caff,
            qmpSocketPath: spec.qmpSocketPath,
            vncSocketPath: spec.vncSocketPath,
            pipe: pipe,
            monitorTask: nil
        )
        setSyncEntry(vmId: vmId, entry: SyncEntry(
            pid: pid,
            caffeinatePid: caff?.processIdentifier,
            qmpSocketPath: spec.qmpSocketPath,
            vncSocketPath: spec.vncSocketPath
        ))
        callback(ProcessEvent(
            vmId: vmId,
            kind: .started(pid: pid, qmpSocketPath: spec.qmpSocketPath, vncSocketPath: spec.vncSocketPath, reattached: false)
        ))
    }

    /// Re-attaches to a surviving QEMU process from an earlier MizuVM session so the user
    /// can reconnect to its display, shut it down, or force-stop it without disk lock errors.
    public func attachExternal(vmId: UUID, match: RunningQemuMatch) {
        if isRunning(vmId) { return }
        guard Darwin.kill(match.pid, 0) == 0 else { return }

        let pid = match.pid
        let monitor = Task.detached { [weak self] in
            while !Task.isCancelled {
                if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
                    break
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if !Task.isCancelled {
                await self?.handleExit(vmId: vmId, pid: pid, status: 0)
            }
        }

        active[vmId] = ActiveProcess(
            pid: pid,
            process: nil,
            caffeinate: nil,
            qmpSocketPath: match.qmpSocketPath,
            vncSocketPath: match.vncSocketPath,
            pipe: nil,
            monitorTask: monitor
        )
        setSyncEntry(vmId: vmId, entry: SyncEntry(
            pid: pid,
            caffeinatePid: nil,
            qmpSocketPath: match.qmpSocketPath,
            vncSocketPath: match.vncSocketPath
        ))
        onEvent(ProcessEvent(
            vmId: vmId,
            kind: .started(pid: pid, qmpSocketPath: match.qmpSocketPath, vncSocketPath: match.vncSocketPath, reattached: true)
        ))
    }

    public func forceStop(_ vmId: UUID) {
        guard let entry = active[vmId] else { return }
        let pid = entry.pid
        let qmp = entry.qmpSocketPath
        Task.detached(priority: .userInitiated) {
            if let qmp {
                _ = try? QmpClient(socketPath: qmp, timeoutSeconds: 1).quit()
            }
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGTERM)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    public func stopAll() {
        for (_, entry) in active {
            if let proc = entry.process, proc.isRunning {
                proc.terminate()
            } else if Darwin.kill(entry.pid, 0) == 0 {
                _ = Darwin.kill(entry.pid, SIGTERM)
            }
        }
    }

    /// Synchronous shutdown safe to call directly from `NSApplicationDelegate.applicationWillTerminate`
    /// so QEMU child processes are terminated cleanly before the app exits (never orphaned!).
    public nonisolated func stopAllSync(graceSeconds: Double = 2.2) {
        syncLock.lock()
        let entries = Array(syncEntries.values)
        syncEntries.removeAll()
        syncLock.unlock()
        guard !entries.isEmpty else { return }

        for entry in entries {
            if let cPid = entry.caffeinatePid {
                _ = Darwin.kill(cPid, SIGTERM)
            }
            if Darwin.kill(entry.pid, 0) == 0 {
                _ = Darwin.kill(entry.pid, SIGTERM)
            }
        }

        let deadline = Date().addingTimeInterval(graceSeconds)
        while Date() < deadline {
            let anyAlive = entries.contains { Darwin.kill($0.pid, 0) == 0 }
            if !anyAlive { break }
            Thread.sleep(forTimeInterval: 0.08)
        }

        for entry in entries {
            if Darwin.kill(entry.pid, 0) == 0 {
                _ = Darwin.kill(entry.pid, SIGKILL)
            }
            if let qmp = entry.qmpSocketPath {
                try? FileManager.default.removeItem(atPath: qmp)
            }
            if let vnc = entry.vncSocketPath {
                try? FileManager.default.removeItem(atPath: vnc)
            }
        }
    }

    /// Discovers any currently running `qemu-system-*` process matching either this VM's
    /// QMP socket path or primary disk image path.
    public static func findRunningQemu(
        diskPath: String,
        qmpSocketPath: String,
        vncSocketPath: String
    ) -> RunningQemuMatch? {
        let fm = FileManager.default
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axww", "-o", "pid=,command="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let spaceIdx = line.firstIndex(where: \.isWhitespace) else { continue }
            guard let pid = Int32(line[..<spaceIdx]) else { continue }
            let cmd = String(line[spaceIdx...]).trimmingCharacters(in: .whitespaces)
            guard cmd.contains("qemu-system-") else { continue }

            let matchesQmp = !qmpSocketPath.isEmpty && cmd.contains(qmpSocketPath)
            let matchesDisk = !diskPath.isEmpty && cmd.contains(diskPath)
            guard matchesQmp || matchesDisk else { continue }

            let liveQmp = (matchesQmp && QmpClient(socketPath: qmpSocketPath, timeoutSeconds: 1).isReachable())
                ? qmpSocketPath : nil
            let liveVnc = (!vncSocketPath.isEmpty && cmd.contains(vncSocketPath) && fm.fileExists(atPath: vncSocketPath))
                ? vncSocketPath : nil
            return RunningQemuMatch(pid: pid, qmpSocketPath: liveQmp, vncSocketPath: liveVnc)
        }
        return nil
    }

    private func setSyncEntry(vmId: UUID, entry: SyncEntry?) {
        syncLock.lock()
        if let entry {
            syncEntries[vmId] = entry
        } else {
            syncEntries.removeValue(forKey: vmId)
        }
        syncLock.unlock()
    }

    private func handleExit(vmId: UUID, pid: Int32, status: Int32) {
        guard let current = active[vmId], current.pid == pid else { return }
        if let entry = active.removeValue(forKey: vmId) {
            entry.monitorTask?.cancel()
            entry.caffeinate?.terminate()
            setSyncEntry(vmId: vmId, entry: nil)
            if let qmp = entry.qmpSocketPath {
                try? FileManager.default.removeItem(atPath: qmp)
            }
            if let vnc = entry.vncSocketPath {
                try? FileManager.default.removeItem(atPath: vnc)
            }
        }
        onEvent(ProcessEvent(vmId: vmId, kind: .exited(status: status)))
    }
}
