import MizuCore
import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var hoveredId = StateBox<UUID?>(nil)
    @StateObject private var confirmDeleteVM = StateBox<VMConfig?>(nil)

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $model.selectedVMId) {
                Section("Virtual Machines") {
                    ForEach(model.vms) { vm in
                        vmRow(vm)
                            .tag(vm.id)
                            .onHover { isHovering in
                                hoveredId.value = isHovering ? vm.id : (hoveredId.value == vm.id ? nil : hoveredId.value)
                            }
                            .contextMenu {
                                vmContextMenu(vm)
                            }
                    }
                }
            }
            .listStyle(.sidebar)

            runtimeStatusPill
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showingNewVM = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("New Virtual Machine (⌘N)")
            }
            ToolbarItem(placement: .automatic) {
                Menu {
                    Button {
                        if let path = FilePicker.pickFile(title: "Import UTM Bundle (In-Place)", extensions: ["utm"], allowDirectories: true) {
                            model.importUTMBundle(at: path, cloneDisk: false)
                        }
                    } label: {
                        Label("Import .utm (Link Disk)", systemImage: "link")
                    }
                    Button {
                        if let path = FilePicker.pickFile(title: "Import UTM Bundle (APFS Clone)", extensions: ["utm"], allowDirectories: true) {
                            model.importUTMBundle(at: path, cloneDisk: true)
                        }
                    } label: {
                        Label("Import .utm (APFS Clone Disk)", systemImage: "doc.on.doc")
                    }
                    Divider()
                    Button {
                        model.rescanLocalVMs()
                    } label: {
                        Label("Rescan Local VMs & ISOs", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help("Import or Rescan")
            }
        }
        .confirmationDialog(
            "Remove \(confirmDeleteVM.value?.name ?? "VM") from mizuVM?",
            isPresented: Binding(
                get: { confirmDeleteVM.value != nil },
                set: { if !$0 { confirmDeleteVM.value = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = confirmDeleteVM.value {
                Button("Remove From List (Keep Disk)", role: .destructive) {
                    model.removeVM(target.id, deleteDisk: false)
                    confirmDeleteVM.value = nil
                }
                if target.diskPath.hasPrefix(model.store.disksDir) {
                    Button("Remove & Delete Managed Disk", role: .destructive) {
                        model.removeVM(target.id, deleteDisk: true)
                        confirmDeleteVM.value = nil
                    }
                }
                Button("Cancel", role: .cancel) {
                    confirmDeleteVM.value = nil
                }
            }
        }
    }

    private func vmRow(_ vm: VMConfig) -> some View {
        let state = model.runtimeState(for: vm.id)
        let accent = MizuTheme.accentColor(for: vm.osFamily, backend: vm.backend)

        return HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                OSIconView(
                    iconName: vm.effectiveIconName,
                    fallbackSymbol: vm.osFamily.sfSymbol,
                    accent: accent,
                    size: 36,
                    showGlassBackdrop: true
                )
                if state.status == .running || state.status == .starting {
                    Circle()
                        .fill(MizuTheme.statusColor(for: state.status))
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(vm.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if vm.backend == .aero3d {
                        Text("3D")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .mizuGlassCapsule(.regular, tint: MizuTheme.aeroCyan.opacity(0.32))
                            .foregroundStyle(MizuTheme.aeroCyan)
                    }
                }
                HStack(spacing: 5) {
                    if vm.utmSuspendedWarning {
                        Image(systemName: "pause.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Text("Suspended in UTM")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text("\(vm.architecture.rawValue) • \(MizuTheme.formatMB(vm.memoryMB))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 4)

            if hoveredId.value == vm.id || state.status == .running {
                Button {
                    if state.status == .running {
                        model.gracefulShutdownVM(vm.id)
                    } else {
                        model.startVM(vm.id)
                    }
                } label: {
                    Image(systemName: state.status == .running ? "stop.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(state.status == .running ? .red : MizuTheme.waterAccent)
                        .frame(width: 24, height: 24)
                        .mizuGlassCircle(.regular, interactive: true)
                }
                .buttonStyle(.plain)
                .help(state.status == .running ? "ACPI Shut Down" : "Start VM")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func vmContextMenu(_ vm: VMConfig) -> some View {
        let running = model.runtimeState(for: vm.id).status == .running
        if running {
            Button("Shut Down (ACPI)") { model.gracefulShutdownVM(vm.id) }
            Button("Force Stop") { model.forceStopVM(vm.id) }
            Button("Snapshots…") { model.snapshotsVMId = vm.id }
        } else {
            Button("Start") { model.startVM(vm.id) }
        }
        Divider()
        Button("Settings…") { model.editingVM = vm }
        Button("Reveal Disk in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: vm.diskPath)])
        }
        Divider()
        Button("Remove…", role: .destructive) {
            confirmDeleteVM.value = vm
        }
    }

    private var runtimeStatusPill: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle()
                    .fill(model.aeroRuntime != nil ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(model.aeroRuntime != nil ? "Aero 3D Metal Ready" : "Aero 3D Missing")
                    .font(.caption2.weight(.semibold))
                Spacer()
                Image(systemName: "sparkles")
                    .font(.caption2)
                    .foregroundStyle(MizuTheme.aeroCyan)
            }
            HStack(spacing: 7) {
                Circle()
                    .fill((model.qemuX86Available || model.qemuI386Available) ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text("QEMU \((model.qemuX86Available && model.qemuI386Available) ? "x86_64 + i386" : "Partial") • \(model.discoveredISOs.count) ISOs")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .mizuGlassRoundedRect(cornerRadius: 12, variant: .regular)
    }
}
