import AppKit
import Darwin
import Foundation
import ImageIO
import MizuCore
import SwiftUI

extension AppModel {
    func moveVMs(from source: IndexSet, to destination: Int) {
        vms.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func moveVMs(withIdStrings idStrings: [String], to destination: Int) {
        let uuids = Set(idStrings.compactMap(UUID.init(uuidString:)))
        let offsets = IndexSet(vms.indices.filter { uuids.contains(vms[$0].id) })
        guard !offsets.isEmpty else { return }
        let clamped = max(0, min(vms.count, destination))
        vms.move(fromOffsets: offsets, toOffset: clamped)
        persist()
    }

    func moveVM(_ id: UUID, delta: Int) {
        guard let idx = vms.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + delta
        guard target >= 0 && target < vms.count else { return }
        let item = vms.remove(at: idx)
        vms.insert(item, at: target)
        persist()
    }

    func canMoveVM(_ id: UUID, delta: Int) -> Bool {
        guard let idx = vms.firstIndex(where: { $0.id == id }) else { return false }
        let target = idx + delta
        return target >= 0 && target < vms.count
    }

    func canSelectAdjacentVM(delta: Int) -> Bool {
        guard let currentId = selectedVM?.id,
              let idx = vms.firstIndex(where: { $0.id == currentId }) else { return false }
        let target = idx + delta
        return target >= 0 && target < vms.count
    }

    func selectAdjacentVM(delta: Int) {
        guard let currentId = selectedVM?.id,
              let idx = vms.firstIndex(where: { $0.id == currentId }) else { return }
        let target = idx + delta
        guard target >= 0 && target < vms.count else { return }
        selectedVMId = vms[target].id
    }

    func beginRenaming(_ id: UUID) {
        guard vms.contains(where: { $0.id == id }) else { return }
        selectedVMId = id
        renamingVMId = id
    }

    func setRetinaMode(_ id: UUID, enabled: Bool) {
        guard let idx = vms.firstIndex(where: { $0.id == id }) else { return }
        guard vms[idx].retinaMode != enabled else { return }
        vms[idx].retinaMode = enabled
        displaySessions[id]?.retinaMode = enabled
        persist()
    }

    func commitRename(_ id: UUID, newName: String) {
        renamingVMId = nil
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = vms.firstIndex(where: { $0.id == id }),
              vms[idx].name != trimmed else { return }
        vms[idx].name = trimmed
        persist()
        showToast("Renamed to \(trimmed)")
    }

    func cancelRenaming() {
        renamingVMId = nil
    }

    func setVMIcon(_ id: UUID, iconName: String?) {
        guard let idx = vms.firstIndex(where: { $0.id == id }) else { return }
        var resolved = iconName
        if let path = iconName, path.contains("/"), !path.hasPrefix(store.iconsDir) {
            do {
                resolved = try store.importCustomIcon(from: path, for: id)
            } catch {
                errorMessage = "Failed to import custom icon: \(error.localizedDescription)"
                return
            }
        }
        if let prev = vms[idx].iconName {
            OSIconStore.shared.invalidate(prev)
        }
        if let resolved {
            OSIconStore.shared.invalidate(resolved)
        }
        vms[idx].iconName = resolved
        persist()
        showToast("Updated icon for \(vms[idx].name)")
    }

    func cloneVM(_ id: UUID) {
        guard let idx = vms.firstIndex(where: { $0.id == id }) else { return }
        let source = vms[idx]
        if runtimeState(for: id).status == .running {
            errorMessage = "Shut down \(source.name) before cloning its disk."
            return
        }
        if source.utmSuspendedWarning {
            errorMessage = "Shut down \(source.name) cleanly in UTM before cloning."
            return
        }

        let cloneName = Self.uniqueCloneName(base: source.name, existing: vms.map(\.name))
        let disksDir = store.disksDir
        let srcDisk = source.diskPath
        let newId = UUID()
        let destDisk = "\(disksDir)/\(UtmImporter.slug(cloneName))-\(newId.uuidString.prefix(6).lowercased()).qcow2"

        showToast("Cloning \(source.name)…")
        Task.detached {
            do {
                try FileManager.default.createDirectory(atPath: disksDir, withIntermediateDirectories: true)
                try UtmImporter.cloneFileAPFS(from: srcDisk, to: destDisk)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    var copy = source
                    copy.id = newId
                    copy.name = cloneName
                    copy.diskPath = destDisk
                    copy.macAddress = VMConfig.randomMacAddress()
                    copy.sourceUtmPath = nil
                    copy.utmSuspendedWarning = false
                    copy.createdAt = Date()

                    let insertIdx = min(idx + 1, self.vms.count)
                    self.vms.insert(copy, at: insertIdx)
                    self.selectedVMId = copy.id
                    self.persist()
                    self.refreshAllDiskStats()
                    self.showToast("Cloned to \(cloneName)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "Clone failed: \(error.localizedDescription)"
                }
            }
        }
    }

    static func uniqueCloneName(base: String, existing: [String]) -> String {
        let existingSet = Set(existing)
        let first = "\(base) Copy"
        if !existingSet.contains(first) { return first }
        var n = 2
        while existingSet.contains("\(base) Copy \(n)") {
            n += 1
        }
        return "\(base) Copy \(n)"
    }

    // MARK: - QMP & Guest Controls

    func gracefulShutdownVM(_ id: UUID) {
        let current = runtimeState(for: id)
        if current.status == .stopping {
            forceStopVM(id)
            return
        }
        captureScreenshot(id, silent: true)

        if let cfg = vms.first(where: { $0.id == id }), !cfg.osFamily.supportsACPI {
            forceStopVM(id)
            return
        }
        guard let sock = current.qmpSocketPath else {
            forceStopVM(id)
            return
        }
        var s = current
        s.status = .stopping
        s.logLines.append("==> Sending ACPI shutdown via QMP")
        runtimeStates[id] = s
        Task.detached(priority: .userInitiated) {
            do {
                try QmpClient(socketPath: sock, timeoutSeconds: 2).powerdown()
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
        captureScreenshot(id, silent: true)
        displaySessions.removeValue(forKey: id)?.disconnect()
        var s = runtimeState(for: id)
        if s.status == .running || s.status == .starting {
            s.status = .stopping
            s.logLines.append("==> Stopping QEMU")
            runtimeStates[id] = s
        }
        Task.detached(priority: .userInitiated) { [runner] in
            await runner?.forceStop(id)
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

    func captureScreenshot(_ id: UUID, silent: Bool = false) {
        let png = store.screenshotPath(for: id)

        // Zero-overhead native path: encode latest in-memory RFB framebuffer directly without stalling QEMU
        if let image = displaySessions[id]?.latestImage {
            Task.detached(priority: .utility) { [weak self] in
                if silent && ScreenshotCodec.isMostlyBlank(image) {
                    return
                }
                do {
                    try ScreenshotCodec.savePNG(image, to: png)
                    await MainActor.run { [weak self] in
                        self?.recordUpdatedScreenshot(vmId: id, pngPath: png, cgImage: image, silent: silent)
                    }
                } catch {
                    if !silent {
                        await MainActor.run { [weak self] in
                            self?.errorMessage = "Screenshot failed: \(error.localizedDescription)"
                        }
                    }
                }
            }
            return
        }

        // External QEMU window fallback via QMP screendump
        guard let sock = runtimeState(for: id).qmpSocketPath else { return }
        let ppm = "/tmp/mizuvm-shot-\(id.uuidString.prefix(8)).ppm"
        Task.detached(priority: .utility) { [weak self] in
            do {
                try QmpClient(socketPath: sock).screendump(toPPMPath: ppm)
                try VMStore.convertPPMToPNG(ppmPath: ppm, pngPath: png)
                let loaded = Self.loadCGImage(atPath: png)
                await MainActor.run { [weak self] in
                    self?.recordUpdatedScreenshot(vmId: id, pngPath: png, cgImage: loaded, silent: silent)
                }
            } catch {
                if !silent {
                    await MainActor.run { [weak self] in
                        self?.errorMessage = "Screenshot failed: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    func preloadHeroImages() {
        for vm in vms {
            _ = heroImage(for: vm)
        }
    }

    /// Returns cached hero `NSImage` without ever performing synchronous disk I/O inside `body`.
    func heroImage(for vm: VMConfig) -> NSImage? {
        guard let path = vm.screenshotPath, !path.isEmpty else { return nil }
        let version = screenshotVersions[vm.id] ?? 0
        let cacheKey = "\(path)#\(version)"
        if let cached = heroImages[vm.id], heroImageRequestedKeys[vm.id] == cacheKey {
            return cached
        }
        if heroImageRequestedKeys[vm.id] != cacheKey {
            heroImageRequestedKeys[vm.id] = cacheKey
            let vmId = vm.id
            Task.detached(priority: .utility) { [weak self] in
                let loaded = Self.loadCGImage(atPath: path)
                await MainActor.run { [weak self] in
                    guard let self, self.heroImageRequestedKeys[vmId] == cacheKey, let loaded else { return }
                    self.heroImages[vmId] = NSImage(
                        cgImage: loaded,
                        size: NSSize(width: loaded.width, height: loaded.height)
                    )
                }
            }
        }
        return heroImages[vm.id]
    }

    private nonisolated static func loadCGImage(atPath path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private func recordUpdatedScreenshot(vmId: UUID, pngPath: String, cgImage: CGImage?, silent: Bool) {
        guard let idx = vms.firstIndex(where: { $0.id == vmId }) else { return }
        let nextVersion = (screenshotVersions[vmId] ?? 0) + 1
        let cacheKey = "\(pngPath)#\(nextVersion)"
        heroImageRequestedKeys[vmId] = cacheKey
        if let cgImage {
            heroImages[vmId] = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
        }
        if vms[idx].screenshotPath != pngPath {
            vms[idx].screenshotPath = pngPath
            persist()
        }
        screenshotVersions[vmId] = nextVersion
        if !silent {
            showToast("Screenshot captured")
        }
    }

    /// Captures a first preview ~8 seconds after boot so newly started VMs update quickly.
    func scheduleInitialAutoScreenshot(for vmId: UUID) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, self.runtimeState(for: vmId).status == .running else { return }
            self.captureScreenshot(vmId, silent: true)
        }
    }

    /// Runs a UTM-style periodic preview refresher (every 20 seconds) while any VM is running,
    /// and automatically stops when all VMs are powered off (0% idle overhead).
    func syncAutoScreenshotTimer() {
        let anyRunning = runtimeStates.values.contains { $0.status == .running }
        if !anyRunning {
            screenshotSchedulerTask?.cancel()
            screenshotSchedulerTask = nil
            return
        }
        guard screenshotSchedulerTask == nil else { return }
        screenshotSchedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled, let self else { break }
                let runningIds = self.runtimeStates.compactMap { $0.value.status == .running ? $0.key : nil }
                if runningIds.isEmpty {
                    self.screenshotSchedulerTask = nil
                    break
                }
                for vmId in runningIds {
                    self.captureScreenshot(vmId, silent: true)
                }
            }
        }
    }

    /// Scans running `qemu-system-*` processes and automatically re-attaches to any VM
    /// that survived an earlier app exit or crash with a live QMP or VNC socket.
    func reattachRunningVMs() {
        let candidates = vms.filter { runtimeState(for: $0.id).status == .stopped }
        guard !candidates.isEmpty else { return }
        let storeRef = store
        let runnerRef = runner!

        Task.detached {
            for vm in candidates {
                let qmp = storeRef.qmpSocketPath(for: vm.id)
                let vnc = storeRef.vncSocketPath(for: vm.id)
                if let match = ProcessRunner.findRunningQemu(
                    diskPath: vm.diskPath,
                    qmpSocketPath: qmp,
                    vncSocketPath: vnc
                ), match.hasLiveControl {
                    await runnerRef.attachExternal(vmId: vm.id, match: match)
                }
            }
        }
    }

    /// Stops a stuck/socketless orphaned QEMU process holding the VM disk and launches fresh.
    func stopOrphanedAndRestart(vmId: UUID, pid: Int32) {
        orphanedRecovery = nil
        guard let config = vms.first(where: { $0.id == vmId }) else { return }
        showToast("Stopping previous \(config.name) process (PID \(pid))…")
        let qmp = store.qmpSocketPath(for: vmId)
        let vnc = config.displayMode == .nativeWindow ? store.vncSocketPath(for: vmId) : nil

        Task.detached { [weak self] in
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGTERM)
                for _ in 0..<25 {
                    if Darwin.kill(pid, 0) != 0 { break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if Darwin.kill(pid, 0) == 0 {
                    _ = Darwin.kill(pid, SIGKILL)
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.launchFreshVM(config: config, qmp: qmp, vnc: vnc)
            }
        }
    }
}
