import AppKit
import MizuCore
import SwiftUI

struct VMDisplayWindow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let vmId: UUID

    private var vm: VMConfig? {
        model.vms.first { $0.id == vmId }
    }

    private var state: VMRuntimeState {
        model.runtimeState(for: vmId)
    }

    private var session: VMDisplaySession? {
        model.displaySessions[vmId]
    }

    private var isRunning: Bool {
        state.status == .running || state.status == .starting || state.status == .stopping
    }

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.07)
                .ignoresSafeArea()

            if let vm, let session {
                VMDisplayCanvasContainer(vm: vm, session: session, isRunning: isRunning)
            } else if let vm {
                stoppedOverlay(for: vm)
            } else {
                Text("Virtual machine not found.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(vm?.name ?? "mizuVM Display")
        .frame(minWidth: 680, minHeight: 500)
        .toolbar {
            if let vm {
                toolbarContent(for: vm)
            }
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(for vm: VMConfig) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if let session, session.isConnected {
                Text("\(session.guestWidth)×\(session.guestHeight)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                if isRunning {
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
                    Divider()
                    Button(role: .destructive) {
                        model.forceStopVM(vm.id)
                    } label: {
                        Label("Force Stop", systemImage: "stop.fill")
                    }
                } else {
                    Button {
                        model.startVM(vm.id)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                }
            } label: {
                Label("Power", systemImage: isRunning ? "power" : "play.fill")
            }
            .help("Power Controls")

            Button {
                model.sendCtrlAltDel(vm.id)
            } label: {
                Label("Ctrl+Alt+Del", systemImage: "keyboard")
            }
            .disabled(!isRunning)
            .help("Send Ctrl+Alt+Del")

            cdMenu(for: vm)

            if let session {
                Button {
                    session.isMouseCaptured.toggle()
                } label: {
                    Label(
                        session.isMouseCaptured ? "Release Mouse (⌃⌥)" : "Capture Mouse",
                        systemImage: session.isMouseCaptured ? "cursorarrow.click.badge.clock" : "cursorarrow.motionlines"
                    )
                }
                .disabled(!session.isConnected)
                .help("Capture or Release Mouse (⌃⌥)")

                Menu {
                    Picker("Scaling", selection: Binding(
                        get: { session.scaleMode },
                        set: { session.scaleMode = $0 }
                    )) {
                        ForEach(DisplayScaleMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    if vm.dynamicResolution {
                        Divider()
                        Button("Match Window Resolution") {
                            if let win = NSApp.keyWindow {
                                let size = win.contentLayoutRect.size
                                session.requestExactGuestResize(width: Int(size.width), height: Int(size.height))
                            }
                        }
                    }
                    Divider()
                    Button("Send Clipboard to Guest") {
                        session.sendHostClipboardToGuest()
                        model.showToast("Sent clipboard text to guest")
                    }
                } label: {
                    Label("Display", systemImage: "aspectratio")
                }
                .disabled(!session.isConnected)
                .help("Display Scaling & Resolution")
            }

            Button {
                model.captureScreenshot(vm.id)
            } label: {
                Label("Screenshot", systemImage: "camera")
            }
            .disabled(!isRunning)
            .help("Capture Screenshot")

            Button {
                model.snapshotsVMId = vm.id
            } label: {
                Label("Snapshots", systemImage: "clock.arrow.circlepath")
            }
            .disabled(!isRunning)
            .help("Snapshots")
        }
    }

    private func cdMenu(for vm: VMConfig) -> some View {
        Menu {
            if let current = vm.cdromISOPath {
                Text("Mounted: \(URL(fileURLWithPath: current).lastPathComponent)")
                Button("Eject CD / ISO") {
                    model.changeCD(vmId: vm.id, isoPath: nil)
                }
                Divider()
            }
            if !model.discoveredISOs.isEmpty {
                Section("Driver & OS ISOs") {
                    ForEach(model.discoveredISOs) { iso in
                        Button("\(iso.name) (\(MizuTheme.formatBytes(iso.sizeBytes)))") {
                            model.changeCD(vmId: vm.id, isoPath: iso.path)
                        }
                    }
                }
                Divider()
            }
            Button("Browse…") {
                if let path = FilePicker.pickFile(title: "Choose ISO Image", extensions: ["iso"]) {
                    model.changeCD(vmId: vm.id, isoPath: path)
                }
            }
        } label: {
            Label("CD/ISO", systemImage: vm.cdromISOPath == nil ? "opticaldisc" : "opticaldisc.fill")
        }
        .help("Mount or Eject CD/ISO")
    }

    private func stoppedOverlay(for vm: VMConfig) -> some View {
        VStack(spacing: 16) {
            OSIconView(
                iconName: vm.effectiveIconName,
                fallbackSymbol: vm.osFamily.sfSymbol,
                accent: MizuTheme.accentColor(for: vm.osFamily, backend: vm.backend),
                size: 56,
                showGlassBackdrop: true
            )
            Text("\(vm.name) is powered off")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)

            MizuGlassContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        model.startVM(vm.id)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .padding(.horizontal, 8)
                    }
                    .mizuGlassButton(prominent: true, tint: MizuTheme.waterAccent)

                    Button("Close") {
                        dismiss()
                    }
                    .mizuGlassButton()
                }
            }
        }
        .padding(28)
        .mizuGlassRoundedRect(cornerRadius: 20, variant: .regular)
    }
}

private struct VMDisplayCanvasContainer: View {
    let vm: VMConfig
    @ObservedObject var session: VMDisplaySession
    let isRunning: Bool

    var body: some View {
        ZStack {
            VMCanvasRepresentable(session: session, usesAbsoluteMouse: vm.usbTablet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !session.isConnected && isRunning {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text(session.statusText.isEmpty ? "Starting \(vm.name)…" : session.statusText)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .mizuGlassRoundedRect(cornerRadius: 16, variant: .regular)
            }

            if session.isMouseCaptured {
                VStack {
                    HStack(spacing: 8) {
                        Image(systemName: "cursorarrow.click.2")
                            .font(.caption.weight(.semibold))
                        Text("Mouse captured • Press ⌃⌥ to release")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .mizuGlassCapsule(.regular)
                    .padding(.top, 12)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
    }
}
