import MizuCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        rootSplitContainer
        .overlay(alignment: .bottom) {
            if let toast = model.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "drop.fill")
                        .foregroundStyle(.secondary)
                    Text(toast)
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .mizuGlassCapsule(.regular)
                .shadow(color: .black.opacity(0.20), radius: 14, y: 6)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : MizuMotion.layout, value: model.toastMessage)
        .touchBar {
            MainWindowTouchBar(model: model)
        }
        .sheet(isPresented: $model.showingNewVM) {
            NewVMSheet()
                .environmentObject(model)
        }
        .sheet(item: $model.editingVM) { vm in
            VMSettingsSheet(config: vm)
                .environmentObject(model)
        }
        .sheet(item: $model.iconPickerVM) { vm in
            IconPickerSheet(
                title: vm.name,
                fallbackSymbol: vm.osFamily.sfSymbol,
                defaultIconName: vm.osFamily.defaultIconName,
                currentIcon: vm.iconName
            ) { chosen in
                model.setVMIcon(vm.id, iconName: chosen)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { model.snapshotsVMId != nil },
                set: { if !$0 { model.snapshotsVMId = nil } }
            )
        ) {
            if let snapVMId = model.snapshotsVMId,
               let vm = model.vms.first(where: { $0.id == snapVMId }) {
                SnapshotsSheet(vm: vm)
                    .environmentObject(model)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { model.driverGuideVMId != nil },
                set: { if !$0 { model.driverGuideVMId = nil } }
            )
        ) {
            if let guideId = model.driverGuideVMId {
                DriverGuideSheet(vmId: guideId)
                    .environmentObject(model)
            }
        }
        .alert(
            "MizuVM",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert(
            "Previous \(model.orphanedRecovery?.vmName ?? "VM") Session Active",
            isPresented: Binding(
                get: { model.orphanedRecovery != nil },
                set: { if !$0 { model.orphanedRecovery = nil } }
            )
        ) {
            if let info = model.orphanedRecovery {
                Button("Stop Old Process & Start Fresh", role: .destructive) {
                    model.stopOrphanedAndRestart(vmId: info.vmId, pid: info.pid)
                }
            }
            Button("Cancel", role: .cancel) {
                model.orphanedRecovery = nil
            }
        } message: {
            if let info = model.orphanedRecovery {
                Text("An older QEMU process (PID \(info.pid)) from a previous session is still holding the disk lock without an active display socket.")
            }
        }
    }

    @ViewBuilder
    private var rootSplitContainer: some View {
        if #available(macOS 13.0, *) {
            ModernSplitContainer {
                if let vm = model.selectedVM {
                    VMDetailView(vm: vm)
                } else {
                    emptyState
                }
            }
        } else {
            NavigationView {
                SidebarView()
                    .frame(minWidth: 255, idealWidth: 285, maxWidth: 350)
                if let vm = model.selectedVM {
                    VMDetailView(vm: vm)
                } else {
                    emptyState
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(MizuColors.quaternaryFill)
                    .frame(width: 88, height: 88)
                    .mizuGlassCircle(.regular)
                Image(systemName: "drop.halffull")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            VStack(spacing: 6) {
                Text("Welcome to MizuVM")
                    .font(.largeTitle.bold())
                Text("Create a virtual machine or import an existing UTM bundle.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }

            MizuGlassContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        model.showingNewVM = true
                    } label: {
                        Label("New Virtual Machine", systemImage: "plus")
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                    }
                    .mizuGlassButton()

                    Button {
                        if let path = FilePicker.pickFile(title: "Import UTM Bundle", extensions: ["utm"], allowDirectories: true) {
                            model.importUTMBundle(at: path, cloneDisk: false)
                        }
                    } label: {
                        Label("Import .utm", systemImage: "square.and.arrow.down")
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                    }
                    .mizuGlassButton()
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@available(macOS 13.0, *)
private struct ModernSplitContainer<Detail: View>: View {
    @StateObject private var columnVisibility = StateBox<NavigationSplitViewVisibility>(.all)
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility.value) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 255, ideal: 285, max: 350)
        } detail: {
            detail()
        }
    }
}
