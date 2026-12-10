import AppKit
import Combine
import Foundation
import MizuCore

enum VMDetailTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case logs = "Console"
    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var vms: [VMConfig] = []
    @Published var selectedVMId: UUID?
    @Published var detailTab: VMDetailTab = .overview
    @Published var runtimeStates: [UUID: VMRuntimeState] = [:]
    @Published var displaySessions: [UUID: VMDisplaySession] = [:]
    @Published var discoveredISOs: [DiscoveredISO] = []
    @Published var aeroRuntime: AeroRuntimePaths?
    @Published var qemuX86Available: Bool = false
    @Published var qemuI386Available: Bool = false
    @Published var diskStatsCache: [UUID: VMDiskStats] = [:]
    @Published var screenshotVersions: [UUID: Int] = [:]
    @Published var heroImages: [UUID: NSImage] = [:]
    var heroImageRequestedKeys: [UUID: String] = [:]

    @Published var showingNewVM = false
    @Published var editingVM: VMConfig?
    @Published var iconPickerVM: VMConfig?
    @Published var renamingVMId: UUID?
    @Published var snapshotsVMId: UUID?
    @Published var driverGuideVMId: UUID?
    @Published var orphanedRecovery: (vmId: UUID, vmName: String, pid: Int32)?
    @Published var toastMessage: String?
    @Published var errorMessage: String?

    var openDisplayWindowAction: ((UUID) -> Void)?

    let store: VMStore
    let locator: RuntimeLocator
    let argBuilder: QemuArgBuilder
    var runner: ProcessRunner!
    var screenshotSchedulerTask: Task<Void, Never>?
    private var appActiveObserver: NSObjectProtocol?

    init(store: VMStore = VMStore(), locator: RuntimeLocator = .shared) {
        self.store = store
        self.locator = locator
        self.argBuilder = QemuArgBuilder(locator: locator)

        self.runner = ProcessRunner { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleProcessEvent(event)
            }
        }

        refreshEnvironment()
        loadOrDiscoverVMs()

        // Automatically re-sync UTM suspended state & detect surviving QEMU sessions on app focus
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncExternalUtmStates()
                self?.reattachRunningVMs()
            }
        }
    }

    var selectedVM: VMConfig? {
        guard let id = selectedVMId else { return vms.first }
        return vms.first { $0.id == id }
    }

    func runtimeState(for id: UUID) -> VMRuntimeState {
        runtimeStates[id] ?? VMRuntimeState()
    }

    func refreshEnvironment() {
        aeroRuntime = locator.locateAeroRuntime()
        qemuX86Available = locator.locateQemuBinary(for: .x86_64, backend: .standard) != nil
        qemuI386Available = locator.locateQemuBinary(for: .i386, backend: .standard) != nil
        discoveredISOs = locator.discoverISOs()
    }

    func loadOrDiscoverVMs() {
        var loaded = store.loadVMs()
        if loaded.isEmpty {
            loaded = store.discoverInitialVMs(locator: locator)
            if !loaded.isEmpty {
                try? store.saveVMs(loaded)
            }
        }
        vms = loaded
        syncExternalUtmStates()
        reattachRunningVMs()
        if selectedVMId == nil || !vms.contains(where: { $0.id == selectedVMId }) {
            selectedVMId = vms.first?.id
        }
        refreshAllDiskStats()
        preloadHeroImages()
    }

    /// Re-checks every UTM-backed VM's live `snapshots.plist` so stopping or shutting down a VM
    /// inside UTM immediately clears its suspended warning here without manual intervention.
    @discardableResult
    func syncExternalUtmStates() -> Bool {
        var changed = false
        let fm = FileManager.default
        for idx in vms.indices {
            guard let utmPath = vms[idx].sourceUtmPath, !utmPath.isEmpty else { continue }
            let liveSuspended = UtmImporter.isBundleSuspended(at: utmPath)
            if vms[idx].utmSuspendedWarning != liveSuspended {
                vms[idx].utmSuspendedWarning = liveSuspended
                if liveSuspended && vms[idx].notes.isEmpty {
                    vms[idx].notes = UtmImporter.suspendedAutoNote
                }
                changed = true
            }
            if !liveSuspended && vms[idx].notes == UtmImporter.suspendedAutoNote {
                vms[idx].notes = ""
                changed = true
            }
            let utmShot = "\(utmPath)/screenshot.png"
            if vms[idx].screenshotPath == nil && fm.fileExists(atPath: utmShot) {
                vms[idx].screenshotPath = utmShot
                changed = true
            }
        }
        if changed {
            persist()
        }
        return changed
    }

    func rescanLocalVMs() {
        refreshEnvironment()
        let synced = syncExternalUtmStates()
        reattachRunningVMs()
        let discovered = store.discoverInitialVMs(locator: locator)
        var added = 0
        for candidate in discovered {
            let exists = vms.contains {
                $0.diskPath == candidate.diskPath
                    || ($0.sourceUtmPath != nil && $0.sourceUtmPath == candidate.sourceUtmPath)
            }
            if !exists {
                vms.append(candidate)
                added += 1
            }
        }
        if added > 0 {
            persist()
            refreshAllDiskStats()
            showToast("Discovered \(added) new VM(s)")
        } else if synced {
            showToast("Updated UTM VM states")
        } else {
            showToast("Rescanned ISOs (\(discoveredISOs.count)) and local VMs")
        }
    }

    func refreshAllDiskStats() {
        let snapshot = vms
        let storeRef = store
        let locatorRef = locator
        Task.detached {
            var map: [UUID: VMDiskStats] = [:]
            for vm in snapshot {
                if let stats = storeRef.diskStats(at: vm.diskPath, locator: locatorRef) {
                    map[vm.id] = stats
                }
            }
            await MainActor.run { [weak self] in
                self?.diskStatsCache = map
            }
        }
    }

    func persist() {
        do {
            try store.saveVMs(vms)
        } catch {
            errorMessage = "Failed to save VM list: \(error.localizedDescription)"
        }
    }

    func addVM(_ config: VMConfig) {
        vms.append(config)
        selectedVMId = config.id
        persist()
        refreshAllDiskStats()
        showToast("Added \(config.name)")
    }

    func updateVM(_ updated: VMConfig) {
        guard let idx = vms.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        if let path = copy.iconName, path.contains("/"), !path.hasPrefix(store.iconsDir) {
            if let imported = try? store.importCustomIcon(from: path, for: copy.id) {
                OSIconStore.shared.invalidate(path)
                OSIconStore.shared.invalidate(imported)
                copy.iconName = imported
            }
        }
        vms[idx] = copy
        displaySessions[copy.id]?.retinaMode = copy.retinaMode
        persist()
        refreshAllDiskStats()
        preloadHeroImages()
    }

    func removeVM(_ id: UUID, deleteDisk: Bool = false) {
        if runtimeState(for: id).status == .running {
            forceStopVM(id)
        }
        guard let idx = vms.firstIndex(where: { $0.id == id }) else { return }
        let removed = vms.remove(at: idx)
        runtimeStates.removeValue(forKey: id)
        if deleteDisk && removed.diskPath.hasPrefix(store.disksDir) {
            try? FileManager.default.removeItem(atPath: removed.diskPath)
        }
        if selectedVMId == id {
            selectedVMId = vms.first?.id
        }
        persist()
        showToast("Removed \(removed.name)")
    }

    func importUTMBundle(at path: String, cloneDisk: Bool) {
        do {
            let dest = cloneDisk ? store.disksDir : nil
            let imported = try UtmImporter().importBundle(at: path, cloneDisksTo: dest)
            addVM(imported)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func launchPreview(for config: VMConfig) -> String {
        let qmp = store.qmpSocketPath(for: config.id)
        let vnc = config.displayMode == .nativeWindow ? store.vncSocketPath(for: config.id) : nil
        if let spec = try? argBuilder.build(
            config: config,
            qmpSocketPath: qmp,
            vncSocketPath: vnc,
            logsDir: store.logsDir,
            pipelineCacheDir: store.pipelineCacheDir,
            verifyDiskExists: false
        ) {
            return spec.shellPreview
        }
        return "(QEMU runtime not available for \(config.architecture.displayName) / \(config.backend.label))"
    }

    func openDisplayWindow(_ id: UUID) {
        openDisplayWindowAction?(id)
    }

    /// Activates any running external QEMU window processes (when `displayMode == .externalWindow`).
    func activateExternalQemuWindows() {
        for vm in vms where vm.displayMode == .externalWindow {
            let state = runtimeState(for: vm.id)
            if (state.status == .running || state.status == .starting),
               let pid = state.pid,
               let app = NSRunningApplication(processIdentifier: pid) {
                app.activate(options: .activateIgnoringOtherApps)
            }
        }
    }

    /// Double-click / primary action: opens and raises an active session window, or launches the VM if stopped.
    func openOrStartVM(_ id: UUID) {
        guard let config = vms.first(where: { $0.id == id }) else { return }
        let state = runtimeState(for: id)
        if state.status == .running || state.status == .starting {
            if config.displayMode == .nativeWindow || state.vncSocketPath != nil {
                openDisplayWindow(id)
            } else if let pid = state.pid, let app = NSRunningApplication(processIdentifier: pid) {
                app.activate(options: .activateIgnoringOtherApps)
            } else {
                showToast("\(config.name) is already running")
            }
            return
        }
        startVM(id)
    }

    // MARK: - Lifecycle & QMP

    func startVM(_ id: UUID) {
        syncExternalUtmStates()
        guard let config = vms.first(where: { $0.id == id }) else { return }
        let currentStatus = runtimeState(for: id).status
        if currentStatus == .running {
            if runtimeState(for: id).vncSocketPath != nil {
                openDisplayWindow(id)
            }
            return
        }
        if currentStatus == .starting {
            return
        }
        if config.utmSuspendedWarning {
            errorMessage = "\(config.name) has a saved suspended state in UTM. Shut it down cleanly inside UTM first."
            return
        }
        let qmp = store.qmpSocketPath(for: id)
        let vnc = config.displayMode == .nativeWindow ? store.vncSocketPath(for: id) : nil
        let diskPath = config.diskPath

        Task.detached { [weak self] in
            let existing = ProcessRunner.findRunningQemu(
                diskPath: diskPath,
                qmpSocketPath: qmp,
                vncSocketPath: vnc ?? ""
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let existing {
                    if existing.hasLiveControl {
                        Task {
                            await self.runner.attachExternal(vmId: id, match: existing)
                            await MainActor.run {
                                if existing.vncSocketPath != nil {
                                    self.openDisplayWindow(id)
                                    self.showToast("Reconnected to running \(config.name) (PID \(existing.pid))")
                                } else {
                                    self.showToast("Re-attached to running \(config.name) (PID \(existing.pid))")
                                }
                            }
                        }
                    } else {
                        self.orphanedRecovery = (vmId: id, vmName: config.name, pid: existing.pid)
                    }
                    return
                }
                self.launchFreshVM(config: config, qmp: qmp, vnc: vnc)
            }
        }
    }

    func launchFreshVM(config: VMConfig, qmp: String, vnc: String?) {
        let id = config.id
        do {
            let spec = try argBuilder.build(
                config: config,
                qmpSocketPath: qmp,
                vncSocketPath: vnc,
                logsDir: store.logsDir,
                pipelineCacheDir: store.pipelineCacheDir,
                verifyDiskExists: true
            )
            var state = runtimeState(for: id)
            state.status = .starting
            state.lastError = nil
            state.vncSocketPath = spec.vncSocketPath
            state.logLines.append("==> Launching \(config.name)")
            state.logLines.append("    \(spec.executablePath)")
            runtimeStates[id] = state

            if let vncPath = spec.vncSocketPath {
                displaySessions[id]?.disconnect()
                let session = VMDisplaySession(
                    vmId: id,
                    socketPath: vncPath,
                    dynamicResolution: config.dynamicResolution,
                    retinaMode: config.retinaMode,
                    initialAbsolutePointer: config.usbTablet
                )
                displaySessions[id] = session
                openDisplayWindowAction?(id)
            }

            let diskPath = config.diskPath
            Task {
                do {
                    try await runner.start(vmId: id, spec: spec, diskPath: diskPath)
                } catch {
                    await MainActor.run {
                        self.displaySessions.removeValue(forKey: id)?.disconnect()
                        var s = self.runtimeState(for: id)
                        s.status = .error
                        s.lastError = error.localizedDescription
                        s.vncSocketPath = nil
                        s.logLines.append("ERROR: \(error.localizedDescription)")
                        self.runtimeStates[id] = s
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearLogs(_ id: UUID) {
        var s = runtimeState(for: id)
        s.logLines.removeAll()
        runtimeStates[id] = s
    }

    func stopAllOnQuit() {
        screenshotSchedulerTask?.cancel()
        screenshotSchedulerTask = nil
        for (vmId, session) in displaySessions {
            if let img = session.latestImage, !ScreenshotCodec.isMostlyBlank(img) {
                let png = store.screenshotPath(for: vmId)
                if (try? ScreenshotCodec.savePNG(img, to: png)) != nil,
                   let idx = vms.firstIndex(where: { $0.id == vmId }),
                   vms[idx].screenshotPath != png {
                    vms[idx].screenshotPath = png
                    persist()
                }
            }
            session.disconnect()
        }
        displaySessions.removeAll()
        runner.stopAllSync(graceSeconds: 2.2)
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toastMessage == msg {
                toastMessage = nil
            }
        }
    }

    private func handleProcessEvent(_ event: ProcessEvent) {
        var state = runtimeState(for: event.vmId)
        switch event.kind {
        case .started(let pid, let qmp, let vnc, let reattached):
            state.status = .running
            state.pid = pid
            state.qmpSocketPath = qmp
            state.vncSocketPath = vnc
            state.startedAt = state.startedAt ?? Date()
            if reattached {
                state.logLines.append("==> Re-attached to running QEMU (PID \(pid))")
            } else {
                state.logLines.append("==> Running (PID \(pid), QMP \(qmp ?? "none"))")
            }
            if let vnc {
                if let existing = displaySessions[event.vmId] {
                    existing.connect()
                } else if let cfg = vms.first(where: { $0.id == event.vmId }) {
                    let session = VMDisplaySession(
                        vmId: event.vmId,
                        socketPath: vnc,
                        dynamicResolution: cfg.dynamicResolution,
                        retinaMode: cfg.retinaMode,
                        initialAbsolutePointer: cfg.usbTablet
                    )
                    displaySessions[event.vmId] = session
                    session.connect()
                }
            }
        case .logLine(let line):
            state.logLines.append(line)
            if state.logLines.count > 1000 {
                state.logLines.removeFirst(state.logLines.count - 1000)
            }
        case .exited(let status):
            displaySessions.removeValue(forKey: event.vmId)?.disconnect()
            state.status = status == 0 || status == 15 ? .stopped : .error
            if status != 0 && status != 15 {
                state.lastError = "QEMU exited with code \(status)"
            }
            state.pid = nil
            state.qmpSocketPath = nil
            state.vncSocketPath = nil
            state.startedAt = nil
            state.logLines.append("==> Exited with status \(status)")
            refreshAllDiskStats()
        }
        runtimeStates[event.vmId] = state
        if case .started = event.kind {
            scheduleInitialAutoScreenshot(for: event.vmId)
            syncAutoScreenshotTimer()
        } else if case .exited = event.kind {
            syncAutoScreenshotTimer()
        }
    }
}
