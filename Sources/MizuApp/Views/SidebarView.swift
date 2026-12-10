import MizuCore
import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var hoveredId = StateBox<UUID?>(nil)
    @StateObject private var confirmDeleteVM = StateBox<VMConfig?>(nil)

    var body: some View {
        List(selection: $model.selectedVMId) {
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
        .listStyle(.sidebar)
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
                    size: 32,
                    showGlassBackdrop: false
                )
                if state.status == .running || state.status == .starting {
                    Circle()
                        .fill(MizuTheme.statusColor(for: state.status))
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(vm.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if vm.utmSuspendedWarning {
                    Text("Suspended in UTM")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("\(vm.architecture.rawValue) • \(MizuTheme.formatMB(vm.memoryMB))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                .help(state.status == .running ? "Shut Down" : "Start")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func vmContextMenu(_ vm: VMConfig) -> some View {
        let running = model.runtimeState(for: vm.id).status == .running
        if running {
            if vm.displayMode == .nativeWindow {
                Button("Open Display Window") { model.openDisplayWindow(vm.id) }
            }
            Button("Shut Down") { model.gracefulShutdownVM(vm.id) }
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
}
