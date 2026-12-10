import MizuCore
import SwiftUI

/// Contextual Touch Bar for the main mizuVM management window.
/// Takes `model` via `@ObservedObject` explicitly because SwiftUI `.touchBar`
/// hosts items in a separate AppKit NSTouchBar tree outside `@EnvironmentObject`.
struct MainWindowTouchBar: View {
    @ObservedObject var model: AppModel

    private var vm: VMConfig? {
        model.selectedVM
    }

    private var state: VMRuntimeState {
        vm.map { model.runtimeState(for: $0.id) } ?? VMRuntimeState()
    }

    private var isRunning: Bool {
        state.status == .running || state.status == .starting || state.status == .stopping
    }

    var body: some View {
        if let vm {
            if model.vms.count > 1 {
                Button {
                    model.selectAdjacentVM(delta: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(!model.canSelectAdjacentVM(delta: -1))

                Button {
                    model.selectAdjacentVM(delta: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(!model.canSelectAdjacentVM(delta: 1))
            }

            if isRunning {
                if vm.displayMode == .nativeWindow {
                    Button {
                        model.openDisplayWindow(vm.id)
                    } label: {
                        Label("Display", systemImage: "macwindow")
                    }
                }

                Button {
                    model.sendCtrlAltDel(vm.id)
                } label: {
                    Text("Ctrl+Alt+Del")
                }

                Button {
                    model.captureScreenshot(vm.id)
                } label: {
                    Image(systemName: "camera")
                }

                Button {
                    model.snapshotsVMId = vm.id
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }

                Button {
                    model.gracefulShutdownVM(vm.id)
                } label: {
                    Label("Shut Down", systemImage: "power")
                }
                .tint(MizuTheme.danger)

                Button {
                    model.forceStopVM(vm.id)
                } label: {
                    Image(systemName: "stop.fill")
                }
                .tint(MizuTheme.danger)
            } else {
                Button {
                    model.startVM(vm.id)
                } label: {
                    Label("Start", systemImage: "play.fill")
                }
                .disabled(vm.utmSuspendedWarning)

                Picker("View", selection: $model.detailTab) {
                    ForEach(VMDetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    model.editingVM = vm
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }

                Button {
                    model.iconPickerVM = vm
                } label: {
                    Image(systemName: "photo")
                }

                Button {
                    model.showingNewVM = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        } else {
            Button {
                model.showingNewVM = true
            } label: {
                Label("New Virtual Machine", systemImage: "plus")
            }

            Button {
                model.rescanLocalVMs()
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
        }
    }
}

/// Contextual Touch Bar for the live VM Display Window.
struct DisplayWindowTouchBar: View {
    @ObservedObject var model: AppModel
    let vm: VMConfig
    let isRunning: Bool

    var body: some View {
        if isRunning, let session = model.displaySessions[vm.id] {
            DisplaySessionTouchBar(model: model, vm: vm, session: session)
        } else if isRunning {
            Button("Ctrl+Alt+Del") {
                model.sendCtrlAltDel(vm.id)
            }
            Button {
                model.captureScreenshot(vm.id)
            } label: {
                Image(systemName: "camera")
            }
            Button {
                model.gracefulShutdownVM(vm.id)
            } label: {
                Label("Shut Down", systemImage: "power")
            }
            .tint(MizuTheme.danger)
        } else {
            Button {
                model.startVM(vm.id)
            } label: {
                Label("Start \(vm.name)", systemImage: "play.fill")
            }
            .disabled(vm.utmSuspendedWarning)
        }
    }
}

/// Live-observing Touch Bar for an active RFB display session, featuring a one-tap
/// Retro PC Keys strip (`Esc`, `Win`, `Alt+Tab`, `Alt+F4`, `PrtSc`, `F1`–`F12`).
private struct DisplaySessionTouchBar: View {
    @ObservedObject var model: AppModel
    let vm: VMConfig
    @ObservedObject var session: VMDisplaySession

    @StateObject private var showKeyStrip = StateBox<Bool>(false)

    private struct RetroKeyDef: Identifiable {
        let id: String
        let label: String
        let keyCodes: [UInt16]
    }

    private static let retroKeys: [RetroKeyDef] = [
        RetroKeyDef(id: "esc", label: "Esc", keyCodes: [0x35]),
        RetroKeyDef(id: "win", label: "Win", keyCodes: [0x37]),
        RetroKeyDef(id: "alt-tab", label: "Alt+Tab", keyCodes: [0x3A, 0x30]),
        RetroKeyDef(id: "alt-f4", label: "Alt+F4", keyCodes: [0x3A, 0x76]),
        RetroKeyDef(id: "prtsc", label: "PrtSc", keyCodes: [0x69]),
        RetroKeyDef(id: "f1", label: "F1", keyCodes: [0x7A]),
        RetroKeyDef(id: "f2", label: "F2", keyCodes: [0x78]),
        RetroKeyDef(id: "f3", label: "F3", keyCodes: [0x63]),
        RetroKeyDef(id: "f4", label: "F4", keyCodes: [0x76]),
        RetroKeyDef(id: "f5", label: "F5", keyCodes: [0x60]),
        RetroKeyDef(id: "f6", label: "F6", keyCodes: [0x61]),
        RetroKeyDef(id: "f7", label: "F7", keyCodes: [0x62]),
        RetroKeyDef(id: "f8", label: "F8", keyCodes: [0x64]),
        RetroKeyDef(id: "f9", label: "F9", keyCodes: [0x65]),
        RetroKeyDef(id: "f10", label: "F10", keyCodes: [0x6D]),
        RetroKeyDef(id: "f11", label: "F11", keyCodes: [0x67]),
        RetroKeyDef(id: "f12", label: "F12", keyCodes: [0x6F]),
    ]

    var body: some View {
        if showKeyStrip.value {
            Button {
                showKeyStrip.value = false
            } label: {
                Image(systemName: "chevron.left")
            }

            Button("Ctrl+Alt+Del") {
                model.sendCtrlAltDel(vm.id)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.retroKeys) { key in
                        Button(key.label) {
                            session.sendKeyCombo(key.keyCodes)
                        }
                        .disabled(!session.isConnected)
                    }
                }
            }
            .frame(minWidth: 340, maxWidth: 720)
        } else {
            Button {
                showKeyStrip.value = true
            } label: {
                Label("F-Keys", systemImage: "keyboard")
            }
            .disabled(!session.isConnected)

            Button {
                session.sendSingleKey(0x37) // Left Windows / Start
            } label: {
                Label("Start", systemImage: "square.grid.2x2")
            }
            .disabled(!session.isConnected)

            Button("Ctrl+Alt+Del") {
                model.sendCtrlAltDel(vm.id)
            }

            Button {
                session.isMouseCaptured.toggle()
            } label: {
                Label(
                    session.isMouseCaptured ? "Release ⌃⌥" : "Mouse",
                    systemImage: session.isMouseCaptured ? "cursorarrow.click.badge.clock" : "cursorarrow.motionlines"
                )
            }
            .tint(session.isMouseCaptured ? MizuTheme.warning : nil)
            .disabled(!session.isConnected)

            Button {
                session.scaleMode = session.scaleMode == .fit ? .actualSize : .fit
            } label: {
                Text(session.scaleMode == .fit ? "1:1" : "Fit")
            }
            .disabled(!session.isConnected)

            Button {
                model.captureScreenshot(vm.id)
            } label: {
                Image(systemName: "camera")
            }

            Button {
                model.gracefulShutdownVM(vm.id)
            } label: {
                Image(systemName: "power")
            }
            .tint(MizuTheme.danger)
        }
    }
}
