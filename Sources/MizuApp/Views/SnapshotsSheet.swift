import Combine
import MizuCore
import SwiftUI

@MainActor
private final class SnapshotsViewState: ObservableObject {
    @Published var snapshots: [VMSnapshotInfo] = []
    @Published var newTag: String = ""
    @Published var busy: Bool = false
    @Published var statusText: String?
}

struct SnapshotsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let vm: VMConfig

    @StateObject private var ui = SnapshotsViewState()

    private var socketPath: String? {
        model.runtimeState(for: vm.id).qmpSocketPath
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Snapshots — \(vm.name)")
                        .font(.title3.bold())
                    Text("Live QEMU qcow2 snapshots via QMP")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(ui.busy || socketPath == nil)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            HStack(spacing: 10) {
                TextField("Snapshot name (e.g. clean-aero)", text: $ui.newTag)
                    .textFieldStyle(.roundedBorder)
                Button("Save Snapshot") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .tint(MizuTheme.waterAccent)
                .disabled(ui.busy || socketPath == nil || ui.newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)

            if let statusText = ui.statusText {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }

            List {
                if ui.snapshots.isEmpty {
                    Text(socketPath == nil ? "Start the VM to manage live snapshots." : "No snapshots saved on this disk yet.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 20)
                } else {
                    ForEach(ui.snapshots) { snap in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.tag)
                                    .font(.body.weight(.semibold))
                                Text("ID \(snap.id) • \(snap.vmSize) • \(snap.date)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore") {
                                restore(snap.tag)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(ui.busy)

                            Button(role: .destructive) {
                                delete(snap.tag)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .disabled(ui.busy)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .frame(width: 540, height: 420)
        .onAppear {
            refresh()
        }
    }

    private func refresh() {
        guard let sock = socketPath else { return }
        ui.busy = true
        ui.statusText = "Querying snapshots…"
        let uiRef = ui
        Task.detached {
            do {
                let list = try QmpClient(socketPath: sock, timeoutSeconds: 15).listSnapshots()
                await MainActor.run {
                    uiRef.snapshots = list
                    uiRef.busy = false
                    uiRef.statusText = nil
                }
            } catch {
                await MainActor.run {
                    uiRef.busy = false
                    uiRef.statusText = "Error: \(error.localizedDescription)"
                }
            }
        }
    }

    private func save() {
        guard let sock = socketPath else { return }
        let tag = ui.newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        ui.busy = true
        ui.statusText = "Saving snapshot '\(tag)'…"
        let uiRef = ui
        Task.detached {
            do {
                _ = try QmpClient(socketPath: sock, timeoutSeconds: 60).saveSnapshot(name: tag)
                let list = try QmpClient(socketPath: sock, timeoutSeconds: 15).listSnapshots()
                await MainActor.run {
                    uiRef.snapshots = list
                    uiRef.newTag = ""
                    uiRef.busy = false
                    uiRef.statusText = "Saved snapshot '\(tag)'."
                }
            } catch {
                await MainActor.run {
                    uiRef.busy = false
                    uiRef.statusText = "Save failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func restore(_ tag: String) {
        guard let sock = socketPath else { return }
        ui.busy = true
        ui.statusText = "Restoring snapshot '\(tag)'…"
        let uiRef = ui
        Task.detached {
            do {
                _ = try QmpClient(socketPath: sock, timeoutSeconds: 60).loadSnapshot(name: tag)
                await MainActor.run {
                    uiRef.busy = false
                    uiRef.statusText = "Restored '\(tag)'."
                }
            } catch {
                await MainActor.run {
                    uiRef.busy = false
                    uiRef.statusText = "Restore failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func delete(_ tag: String) {
        guard let sock = socketPath else { return }
        ui.busy = true
        ui.statusText = "Deleting snapshot '\(tag)'…"
        let uiRef = ui
        Task.detached {
            do {
                _ = try QmpClient(socketPath: sock, timeoutSeconds: 30).deleteSnapshot(name: tag)
                let list = try QmpClient(socketPath: sock, timeoutSeconds: 15).listSnapshots()
                await MainActor.run {
                    uiRef.snapshots = list
                    uiRef.busy = false
                    uiRef.statusText = "Deleted '\(tag)'."
                }
            } catch {
                await MainActor.run {
                    uiRef.busy = false
                    uiRef.statusText = "Delete failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
