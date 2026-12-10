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
        Form {
            Section {
                HStack {
                    TextField("Snapshot Name", text: $ui.newTag, prompt: Text("e.g. clean-aero"))
                    Button("Save Snapshot") {
                        save()
                    }
                    .disabled(ui.busy || socketPath == nil || ui.newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("New Snapshot — \(vm.name)")
            } footer: {
                if let statusText = ui.statusText {
                    Text(statusText)
                } else {
                    Text("Live QEMU qcow2 snapshots via QMP.")
                }
            }

            Section("Saved Snapshots") {
                if ui.snapshots.isEmpty {
                    emptySnapshotsRow
                } else {
                    ForEach(ui.snapshots) { snap in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.tag)
                                    .font(.body.weight(.medium))
                                Text("ID \(snap.id) • \(snap.vmSize) • \(snap.date)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore") {
                                restore(snap.tag)
                            }
                            .controlSize(.small)
                            .disabled(ui.busy)

                            Button(role: .destructive) {
                                delete(snap.tag)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .disabled(ui.busy)
                        }
                    }
                }
            }
        }
        .mizuGroupedForm()
        .frame(width: 520, height: 400)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(ui.busy || socketPath == nil)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    dismiss()
                }
            }
        }
        .onAppear {
            refresh()
        }
    }

    @ViewBuilder
    private var emptySnapshotsRow: some View {
        let message = socketPath == nil
            ? "Start the VM to manage live snapshots."
            : "No snapshots saved on this disk yet."
        if #available(macOS 14.0, *) {
            ContentUnavailableView(
                "No Snapshots",
                systemImage: "clock.arrow.circlepath",
                description: Text(message)
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else {
            Text(message)
                .foregroundStyle(.secondary)
                .padding(.vertical, 12)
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
