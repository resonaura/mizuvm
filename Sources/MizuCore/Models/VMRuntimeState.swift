import Foundation

public enum VMRunStatus: String, Sendable, Equatable {
    case stopped
    case starting
    case running
    case stopping
    case error

    public var label: String {
        switch self {
        case .stopped: return "Stopped"
        case .starting: return "Starting..."
        case .running: return "Running"
        case .stopping: return "Stopping..."
        case .error: return "Error"
        }
    }
}

public struct VMSnapshotInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let tag: String
    public let vmSize: String
    public let date: String
    public let clock: String

    public init(id: String, tag: String, vmSize: String, date: String, clock: String) {
        self.id = id
        self.tag = tag
        self.vmSize = vmSize
        self.date = date
        self.clock = clock
    }
}

public struct VMRuntimeState: Sendable, Equatable {
    public var status: VMRunStatus
    public var pid: Int32?
    public var qmpSocketPath: String?
    public var vncSocketPath: String?
    public var startedAt: Date?
    public var lastError: String?
    public var logLines: [String]

    public init(
        status: VMRunStatus = .stopped,
        pid: Int32? = nil,
        qmpSocketPath: String? = nil,
        vncSocketPath: String? = nil,
        startedAt: Date? = nil,
        lastError: String? = nil,
        logLines: [String] = []
    ) {
        self.status = status
        self.pid = pid
        self.qmpSocketPath = qmpSocketPath
        self.vncSocketPath = vncSocketPath
        self.startedAt = startedAt
        self.lastError = lastError
        self.logLines = logLines
    }
}
