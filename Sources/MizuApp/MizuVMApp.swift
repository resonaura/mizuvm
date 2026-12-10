import AppKit
import Darwin
import SwiftUI

@MainActor
final class MizuAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.isAutomaticCustomizeTouchBarMenuItemEnabled = true
        NSApp.activate(ignoringOtherApps: true)

        // Gracefully stop running QEMU children if MizuVM receives SIGTERM (e.g. pkill/restart)
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { [weak self] in
            self?.model?.stopAllOnQuit()
            NSApp.terminate(nil)
        }
        src.resume()
        termSource = src
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let appWindows = sender.windows.filter {
            $0.level == .normal
                && $0.styleMask.contains(.titled)
                && !$0.isExcludedFromWindowsMenu
                && $0.sheetParent == nil
        }
        guard !appWindows.isEmpty else {
            sender.activate(ignoringOtherApps: true)
            return true
        }

        sender.activate(ignoringOtherApps: true)
        let ordered = sender.orderedWindows.filter { win in appWindows.contains { $0 === win } }
        let remaining = appWindows.filter { win in !ordered.contains { $0 === win } }
        let targets = ordered + remaining

        for win in targets.reversed() {
            if win.isMiniaturized {
                win.deminiaturize(nil)
            }
            win.orderFrontRegardless()
        }
        targets.first?.makeKeyAndOrderFront(nil)
        model?.activateExternalQemuWindows()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stopAllOnQuit()
    }
}

@main
struct MizuVMApp: App {
    @NSApplicationDelegateAdaptor(MizuAppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("MizuVM") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 940, idealWidth: 1120, minHeight: 620, idealHeight: 720)
                .onAppear {
                    delegate.model = model
                    let appModel = model
                    appModel.openDisplayWindowAction = { [weak appModel] id in
                        guard let appModel else { return }
                        DisplayWindowManager.shared.open(vmId: id, model: appModel)
                    }
                }
        }
        .windowStyle(.automatic)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Virtual Machine…") {
                    model.showingNewVM = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Import .utm Bundle…") {
                    if let path = FilePicker.pickFile(title: "Select UTM Bundle (.utm)", extensions: ["utm"], allowDirectories: true) {
                        model.importUTMBundle(at: path, cloneDisk: false)
                    }
                }
                .keyboardShortcut("i", modifiers: .command)

                Divider()

                Button("Rescan Local VMs & ISOs") {
                    model.rescanLocalVMs()
                }
                .keyboardShortcut("r", modifiers: .command)
            }

            CommandMenu("Virtual Machine") {
                Button("Rename…") {
                    if let vm = model.selectedVM {
                        model.beginRenaming(vm.id)
                    }
                }
                .disabled(model.selectedVM == nil)

                Button("Change Icon…") {
                    model.iconPickerVM = model.selectedVM
                }
                .disabled(model.selectedVM == nil)

                Button("Clone…") {
                    if let vm = model.selectedVM {
                        model.cloneVM(vm.id)
                    }
                }
                .disabled(model.selectedVM == nil)

                Divider()

                Button("Move Up") {
                    if let vm = model.selectedVM {
                        model.moveVM(vm.id, delta: -1)
                    }
                }
                .disabled(model.selectedVM.map { !model.canMoveVM($0.id, delta: -1) } ?? true)

                Button("Move Down") {
                    if let vm = model.selectedVM {
                        model.moveVM(vm.id, delta: 1)
                    }
                }
                .disabled(model.selectedVM.map { !model.canMoveVM($0.id, delta: 1) } ?? true)
            }
        }
    }
}
