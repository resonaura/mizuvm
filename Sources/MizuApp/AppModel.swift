import AppKit
import Combine
import Foundation
import MizuCore

@MainActor
final class AppModel: ObservableObject {
    @Published var vms: [VMConfig] = []
    @Published var selectedVMId: UUID?
    @Published var runtimeStates: [UUID: VMRuntimeState] = [:]
    @Published var discoveredISOs: [DiscoveredISO] = []
    @Published var aeroRuntime: AeroRuntimePaths?
    @Published var qemuX86Available: Bool = false
    @Published var qemuI386Available: Bool = false
    @Published var diskStatsCache: [UUID: VMDiskStats] = [:]

    @Published var showingNewVM = false
    @Published var editingVM: VMConfig?
    @Published var snapshotsVMId: UUID?
    @Published var toastMessage: String?
    @Published var errorMessage: String?

    let store: VMStore
    let locator: RuntimeLocator
    let argBuilder: QemuArgBuilder
    private var runner: ProcessRunner!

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
        if selectedVMId == nil || !vms.contains(where: { $0.id == selectedVMId }) {
            selectedVMId = vms.first?.id
        }
        refreshAllDiskStats()
    }

    func rescanLocalVMs() {
        refreshEnvironment()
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
        vms[idx] = updated
        persist()
        refreshAllDiskStats()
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
        if let spec = try? argBuilder.build(
            config: config,
            qmpSocketPath: qmp,
            logsDir: store.logsDir,
            pipelineCacheDir: store.pipelineCacheDir,
            verifyDiskExists: false
        ) {
            return spec.shellPreview
        }
        return "(QEMU runtime not available for \(config.architecture.rawValue) / \(config.backend.label))"
    }

    // MARK: - Lifecycle & QMP

    func startVM(_ id: UUID) {
        guard let config = vms.first(where: { $0.id == id }) else { return }
        if config.utmSuspendedWarning {
            errorMessage = "\(config.name) has a saved suspended state in UTM. Shut it down cleanly inside UTM first, then clear the suspended warning in Settings."
            return
        }
        let qmp = store.qmpSocketPath(for: id)
        do {
            let spec = try argBuilder.build(
                config: config,
                qmpSocketPath: qmp,
                logsDir: store.logsDir,
                pipelineCacheDir: store.pipelineCacheDir,
                verifyDiskExists: true
            )
            var state = runtimeState(for: id)
            state.status = .starting
            state.lastError = nil
            state.logLines.append("==> Launching \(config.name)")
            state.logLines.append("    \(spec.executablePath)")
            runtimeStates[id] = state

            Task {
                do {
                    try await runner.start(vmId: id, spec: spec)
                } catch {
                    await MainActor.run {
                        var s = self.runtimeState(for: id)
                        s.status = .error
                        s.lastError = error.localizedDescription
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

    func gracefulShutdownVM(_ id: UUID) {
        guard let sock = runtimeState(for: id).qmpSocketPath else {
            forceStopVM(id)
            return
        }
        var s = runtimeState(for: id)
        s.status = .stopping
        s.logLines.append("==> Sending ACPI shutdown via QMP")
        runtimeStates[id] = s
        Task.detached {
            do {
                try QmpClient(socketPath: sock).powerdown()
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "ACPI shutdown failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func resetVM(_ id: UUID) {
        guard let sock = runtimeState(for: id).qmpSocketPath else { return }
        Task.detached {
            do {
                try QmpClient(socketPath: sock).reset()
                await MainActor.run { [weak self] in
                    self?.showToast("Sent reset signal")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "Reset failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func forceStopVM(_ id: UUID) {
        Task {
            await runner.forceStop(id)
        }
    }

    func sendCtrlAltDel(_ id: UUID) {
        guard let sock = runtimeState(for: id).qmpSocketPath else { return }
        Task.detached {
            do {
                try QmpClient(socketPath: sock).sendCtrlAltDel()
                await MainActor.run { [weak self] in
                    self?.showToast("Sent Ctrl+Alt+Del")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "Ctrl+Alt+Del failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func changeCD(vmId: UUID, isoPath: String?) {
        guard var config = vms.first(where: { $0.id == vmId }) else { return }
        config.cdromISOPath = isoPath
        updateVM(config)

        guard runtimeState(for: vmId).status == .running,
              let sock = runtimeState(for: vmId).qmpSocketPath else {
            let label = isoPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Ejected"
            showToast("CD set to \(label)")
            return
        }

        Task.detached {
            do {
                try QmpClient(socketPath: sock).changeCD(isoPath: isoPath)
                let label = isoPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Ejected"
                await MainActor.run { [weak self] in
                    self?.showToast("Hot-swapped CD: \(label)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "Live CD swap failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func captureScreenshot(_ id: UUID) {
        guard let sock = runtimeState(for: id).qmpSocketPath else { return }
        let ppm = "/tmp/mizuvm-shot-\(id.uuidString.prefix(8)).ppm"
        let png = store.screenshotPath(for: id)
        Task.detached {
            do {
                try QmpClient(socketPath: sock).screendump(toPPMPath: ppm)
                try VMStore.convertPPMToPNG(ppmPath: ppm, pngPath: png)
                await MainActor.run { [weak self] in
                    guard let self, var vm = self.vms.first(where: { $0.id == id }) else { return }
                    vm.screenshotPath = png
                    self.updateVM(vm)
                    self.showToast("Screenshot captured")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "Screenshot failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func clearLogs(_ id: UUID) {
        var s = runtimeState(for: id)
        s.logLines.removeAll()
        runtimeStates[id] = s
    }

    func stopAllOnQuit() {
        Task {
            await runner.stopAll()
        }
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(for: .seconds(3))
            if toastMessage == msg {
                toastMessage = nil
            }
        }
    }

    private func handleProcessEvent(_ event: ProcessEvent) {
        var state = runtimeState(for: event.vmId)
        switch event.kind {
        case .started(let pid, let qmp):
            state.status = .running
            state.pid = pid
            state.qmpSocketPath = qmp
            state.startedAt = Date()
            state.logLines.append("==> Running (PID \(pid), QMP \(qmp))")
        case .logLine(let line):
            state.logLines.append(line)
            if state.logLines.count > 1000 {
                state.logLines.removeFirst(state.logLines.count - 1000)
            }
        case .exited(let status):
            state.status = status == 0 || status == 15 ? .stopped : .error
            if status != 0 && status != 15 {
                state.lastError = "QEMU exited with code \(status)"
            }
            state.pid = nil
            state.qmpSocketPath = nil
            state.startedAt = nil
            state.logLines.append("==> Exited with status \(status)")
            refreshAllDiskStats()
        }
        runtimeStates[event.vmId] = state
    }
}
