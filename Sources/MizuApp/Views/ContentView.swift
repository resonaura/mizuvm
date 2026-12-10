import MizuCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @StateObject private var columnVisibility = StateBox<NavigationSplitViewVisibility>(.all)

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility.value) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 255, ideal: 285, max: 350)
        } detail: {
            if let vm = model.selectedVM {
                VMDetailView(vm: vm)
            } else {
                emptyState
            }
        }
        .onAppear {
            model.openDisplayWindowAction = { id in
                openWindow(id: "vm-display", value: id)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "drop.fill")
                        .foregroundStyle(MizuTheme.aeroCyan)
                    Text(toast)
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .mizuGlassCapsule(.regular)
                .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28), value: model.toastMessage)
        .sheet(isPresented: $model.showingNewVM) {
            NewVMSheet()
                .environmentObject(model)
        }
        .sheet(item: $model.editingVM) { vm in
            VMSettingsSheet(config: vm)
                .environmentObject(model)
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
        .alert(
            "mizuVM",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var emptyState: some View {
        ZStack {
            MizuTheme.heroGradient
                .opacity(0.22)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(MizuTheme.waterAccent.opacity(0.16))
                        .frame(width: 92, height: 92)
                        .mizuGlassCircle(.regular, tint: MizuTheme.aeroCyan.opacity(0.25))
                    Image(systemName: "drop.halffull")
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(MizuTheme.aeroCyan.gradient)
                }

                VStack(spacing: 6) {
                    Text("Welcome to mizuVM")
                        .font(.largeTitle.bold())
                    Text("Create a virtual machine with Aero 3D Metal acceleration or import an existing UTM bundle.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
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
                        .mizuGlassButton(prominent: true, tint: MizuTheme.waterAccent)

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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
