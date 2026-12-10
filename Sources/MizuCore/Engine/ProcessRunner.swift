import Foundation

public struct ProcessEvent: Sendable {
    public enum Kind: Sendable {
        case started(pid: Int32, qmpSocketPath: String, vncSocketPath: String?)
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
        let process: Process
        let caffeinate: Process?
        let qmpSocketPath: String
        let vncSocketPath: String?
        let pipe: Pipe
    }

    private var active: [UUID: ActiveProcess] = [:]
    private let onEvent: @Sendable (ProcessEvent) -> Void

    public init(onEvent: @escaping @Sendable (ProcessEvent) -> Void) {
        self.onEvent = onEvent
    }

    public func isRunning(_ vmId: UUID) -> Bool {
        active[vmId]?.process.isRunning == true
    }

    public func qmpSocketPath(for vmId: UUID) -> String? {
        active[vmId]?.qmpSocketPath
    }

    public func start(vmId: UUID, spec: QemuLaunchSpec) throws {
        if let existing = active[vmId], existing.process.isRunning {
            return
        }

        // Remove any stale QMP/VNC sockets left behind by an earlier crash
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
            Task {
                await self?.handleExit(vmId: vmId, status: code)
            }
        }

        try proc.run()
        let pid = proc.processIdentifier

        // Prevent macOS idle sleep while the VM is running
        var caff: Process?
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/caffeinate") {
            let c = Process()
            c.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
            c.arguments = ["-i", "-m", "-w", "\(pid)"]
            try? c.run()
            caff = c
        }

        active[vmId] = ActiveProcess(
            process: proc,
            caffeinate: caff,
            qmpSocketPath: spec.qmpSocketPath,
            vncSocketPath: spec.vncSocketPath,
            pipe: pipe
        )
        callback(ProcessEvent(vmId: vmId, kind: .started(pid: pid, qmpSocketPath: spec.qmpSocketPath, vncSocketPath: spec.vncSocketPath)))
    }

    public func forceStop(_ vmId: UUID) {
        guard let entry = active[vmId] else { return }
        if entry.process.isRunning {
            entry.process.terminate()
            let proc = entry.process
            Task {
                try? await Task.sleep(for: .seconds(2))
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        }
    }

    public func stopAll() {
        for (_, entry) in active where entry.process.isRunning {
            entry.process.terminate()
        }
    }

    private func handleExit(vmId: UUID, status: Int32) {
        if let entry = active.removeValue(forKey: vmId) {
            entry.caffeinate?.terminate()
            try? FileManager.default.removeItem(atPath: entry.qmpSocketPath)
            if let vnc = entry.vncSocketPath {
                try? FileManager.default.removeItem(atPath: vnc)
            }
        }
        onEvent(ProcessEvent(vmId: vmId, kind: .exited(status: status)))
    }
}
