import MizuCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var columnVisibility = StateBox<NavigationSplitViewVisibility>(.all)

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility.value) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 340)
        } detail: {
            if let vm = model.selectedVM {
                VMDetailView(vm: vm)
            } else {
                emptyState
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toastMessage {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.25), value: model.toastMessage)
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
        VStack(spacing: 18) {
            Image(systemName: "drop.halffull")
                .font(.system(size: 56))
                .foregroundStyle(MizuTheme.waterAccent.gradient)
            Text("Welcome to mizuVM")
                .font(.largeTitle.bold())
            Text("Create a virtual machine or import an existing UTM bundle to get started.")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    model.showingNewVM = true
                } label: {
                    Label("New Virtual Machine", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(MizuTheme.waterAccent)

                Button {
                    if let path = FilePicker.pickFile(title: "Import UTM Bundle", extensions: ["utm"], allowDirectories: true) {
                        model.importUTMBundle(at: path, cloneDisk: false)
                    }
                } label: {
                    Label("Import .utm", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
