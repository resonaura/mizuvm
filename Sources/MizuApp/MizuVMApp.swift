import AppKit
import SwiftUI

final class MizuAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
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
        WindowGroup("mizuVM") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 940, minHeight: 620)
                .onAppear {
                    delegate.model = model
                }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1120, height: 720)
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
        }

        WindowGroup(id: "vm-display", for: UUID.self) { $vmId in
            if let vmId {
                VMDisplayWindow(vmId: vmId)
                    .environmentObject(model)
            }
        }
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1024, height: 768)
    }
}
