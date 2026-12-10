import AppKit
import Foundation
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

    func beginRenaming(_ id: UUID) {
        guard vms.contains(where: { $0.id == id }) else { return }
        selectedVMId = id
        renamingVMId = id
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
}
