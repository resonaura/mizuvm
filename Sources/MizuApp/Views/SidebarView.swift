import MizuCore
import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var hoveredId = StateBox<UUID?>(nil)
    @StateObject private var confirmDeleteVM = StateBox<VMConfig?>(nil)

    var body: some View {
        List(selection: $model.selectedVMId) {
            if #available(macOS 13.0, *) {
                ForEach(model.vms) { vm in
                    vmRow(vm)
                        .tag(vm.id)
                        .mizuNeutralListRowSelection(model.selectedVMId == vm.id)
                        .contentShape(Rectangle())
                        .draggable(vm.id.uuidString) {
                            dragPreview(vm)
                        }
                        .onHover { isHovering in
                            let next = isHovering ? vm.id : (hoveredId.value == vm.id ? nil : hoveredId.value)
                            if hoveredId.value != next {
                                withAnimation(reduceMotion ? nil : MizuMotion.quick) {
                                    hoveredId.value = next
                                }
                            }
                        }
                }
                .dropDestination(for: String.self) { items, destination in
                    Task { @MainActor in
                        withAnimation(reduceMotion ? nil : MizuMotion.layout) {
                            model.moveVMs(withIdStrings: items, to: destination)
                        }
                    }
                }
            } else {
                ForEach(model.vms) { vm in
                    vmRow(vm)
                        .tag(vm.id)
                        .mizuNeutralListRowSelection(model.selectedVMId == vm.id)
                        .contentShape(Rectangle())
                        .onHover { isHovering in
                            let next = isHovering ? vm.id : (hoveredId.value == vm.id ? nil : hoveredId.value)
                            if hoveredId.value != next {
                                withAnimation(reduceMotion ? nil : MizuMotion.quick) {
                                    hoveredId.value = next
                                }
                            }
                        }
                        .contextMenu {
                            vmContextMenu(vm)
                        }
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                model.openOrStartVM(vm.id)
                            }
                        )
                }
                .onMove { source, destination in
                    withAnimation(reduceMotion ? nil : MizuMotion.layout) {
                        model.moveVMs(from: source, to: destination)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .mizuNeutralSidebarSelection()
        .mizuSidebarPrimaryAction(
            menu: { id in
                if let vm = model.vms.first(where: { $0.id == id }) {
                    vmContextMenu(vm)
                }
            },
            primaryAction: { id in
                model.openOrStartVM(id)
            }
        )
        .animation(reduceMotion ? nil : MizuMotion.layout, value: model.vms.map(\.id))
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
            "Delete \(confirmDeleteVM.value?.name ?? "VM")?",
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
                    Button("Delete VM & Managed Disk", role: .destructive) {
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
        let isRenaming = model.renamingVMId == vm.id

        return HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                OSIconView(
                    iconName: vm.effectiveIconName,
                    fallbackSymbol: vm.osFamily.sfSymbol,
                    size: 32,
                    showGlassBackdrop: false
                )
                if state.status == .running || state.status == .starting || state.status == .stopping {
                    StatusPulseDot(status: state.status, size: 8, strokeBackground: true)
                        .offset(x: 2, y: 2)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : MizuMotion.quick, value: state.status)

            VStack(alignment: .leading, spacing: 2) {
                if isRenaming {
                    InlineRenameField(
                        initialText: vm.name,
                        onCommit: { newName in
                            model.commitRename(vm.id, newName: newName)
                        },
                        onCancel: {
                            model.cancelRenaming()
                        }
                    )
                    .frame(height: 22)
                } else {
                    Text(vm.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                }

                if vm.utmSuspendedWarning {
                    Text("Suspended in UTM")
                        .font(.caption)
                        .foregroundStyle(MizuTheme.warning)
                } else {
                    Text("\(vm.architecture.displayName) • \(MizuTheme.formatMB(vm.memoryMB))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if !isRenaming {
                let isActiveStop = state.status == .running || state.status == .stopping
                let showAction = hoveredId.value == vm.id || isActiveStop
                Button {
                    if isActiveStop {
                        model.gracefulShutdownVM(vm.id)
                    } else {
                        model.startVM(vm.id)
                    }
                } label: {
                    Image(systemName: isActiveStop ? "stop.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isActiveStop ? Color.white : Color.primary)
                        .frame(width: 24, height: 24)
                        .mizuGlassCircle(
                            .regular,
                            tint: isActiveStop ? MizuTheme.danger : nil,
                            interactive: true
                        )
                }
                .buttonStyle(.plain)
                .help(state.status == .stopping ? "Force Stop" : (state.status == .running ? "Shut Down" : "Start"))
                .opacity(showAction ? 1 : 0)
                .scaleEffect(showAction ? 1 : 0.72)
                .offset(x: showAction ? 0 : 4)
                .allowsHitTesting(showAction)
                .accessibilityHidden(!showAction)
                .animation(reduceMotion ? nil : MizuMotion.quick, value: showAction)
                .animation(reduceMotion ? nil : MizuMotion.quick, value: state.status)
            }
        }
        .padding(.vertical, 4)
    }

    private func dragPreview(_ vm: VMConfig) -> some View {
        HStack(spacing: 10) {
            OSIconView(
                iconName: vm.effectiveIconName,
                fallbackSymbol: vm.osFamily.sfSymbol,
                size: 30,
                showGlassBackdrop: false
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)
                Text("\(vm.architecture.displayName) • \(MizuTheme.formatMB(vm.memoryMB))")
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 232)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
        .environment(\.colorScheme, colorScheme)
    }

    @ViewBuilder
    private func vmContextMenu(_ vm: VMConfig) -> some View {
        let running = model.runtimeState(for: vm.id).status == .running
        if running {
            if vm.displayMode == .nativeWindow {
                Button {
                    model.openDisplayWindow(vm.id)
                } label: {
                    Label("Open Display Window", systemImage: "macwindow")
                }
            }
            Button {
                model.gracefulShutdownVM(vm.id)
            } label: {
                Label("Shut Down", systemImage: "power")
            }
            Button {
                model.resetVM(vm.id)
            } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
            }
            Button(role: .destructive) {
                model.forceStopVM(vm.id)
            } label: {
                Label("Force Stop", systemImage: "stop.fill")
            }
            Button {
                model.snapshotsVMId = vm.id
            } label: {
                Label("Snapshots…", systemImage: "clock.arrow.circlepath")
            }
        } else {
            Button {
                model.startVM(vm.id)
            } label: {
                Label("Run", systemImage: "play.fill")
            }
        }

        if DriverGuide.make(for: vm) != nil {
            Button {
                model.driverGuideVMId = vm.id
            } label: {
                Label("Guest Drivers…", systemImage: "wrench.and.screwdriver")
            }
        }

        Divider()

        Button {
            model.editingVM = vm
        } label: {
            Label("Edit…", systemImage: "slider.horizontal.3")
        }
        Button {
            model.beginRenaming(vm.id)
        } label: {
            Label("Rename…", systemImage: "pencil")
        }
        Button {
            model.iconPickerVM = vm
        } label: {
            Label("Change Icon…", systemImage: "photo")
        }
        Button {
            model.cloneVM(vm.id)
        } label: {
            Label("Clone…", systemImage: "doc.on.doc")
        }
        .disabled(running || vm.utmSuspendedWarning)

        Divider()

        Button {
            model.moveVM(vm.id, delta: -1)
        } label: {
            Label("Move Up", systemImage: "arrow.up")
        }
        .disabled(!model.canMoveVM(vm.id, delta: -1))

        Button {
            model.moveVM(vm.id, delta: 1)
        } label: {
            Label("Move Down", systemImage: "arrow.down")
        }
        .disabled(!model.canMoveVM(vm.id, delta: 1))

        Divider()

        Button {
            let target = vm.sourceUtmPath ?? vm.diskPath
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: target)])
        } label: {
            Label("Show in Finder", systemImage: "folder")
        }

        Divider()

        Button(role: .destructive) {
            confirmDeleteVM.value = vm
        } label: {
            Label("Delete…", systemImage: "trash")
        }
    }
}
