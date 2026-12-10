import AppKit
import MizuCore
import SwiftUI

struct VMDisplayWindow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let vmId: UUID

    @StateObject private var showingDriverGuide = StateBox<Bool>(false)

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
            if isRunning {
                Color.black.ignoresSafeArea()
            } else {
                Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            }

            if let vm, let session {
                VMDisplayCanvasContainer(vm: vm, session: session, isRunning: isRunning)
            } else if let vm {
                stoppedOverlay(for: vm)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                Text("Virtual machine not found.")
                    .foregroundStyle(.secondary)
            }
        }
        .animation(reduceMotion ? nil : MizuMotion.smooth, value: isRunning)
        .navigationTitle(vm?.name ?? "MizuVM Display")
        .frame(minWidth: 480, minHeight: 360)
        .background {
            if let session {
                VMDisplayToolbarStatus(session: session)
            } else {
                WindowSubtitleSetter(subtitle: isRunning ? "" : "Powered Off")
            }
        }
        .sheet(isPresented: $showingDriverGuide.value) {
            DriverGuideSheet(vmId: vmId)
                .environmentObject(model)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let vm {
                    toolbarPrimaryActions(for: vm)
                }
            }
        }
        .touchBar {
            if let vm {
                DisplayWindowTouchBar(model: model, vm: vm, isRunning: isRunning)
            }
        }
    }

    @ViewBuilder
    private func toolbarPrimaryActions(for vm: VMConfig) -> some View {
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
                VMDisplayToolbarSessionControls(vm: vm, session: session, model: model)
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

        if DriverGuide.make(for: vm) != nil {
            Button {
                showingDriverGuide.value = true
            } label: {
                Label("Guest Drivers", systemImage: "questionmark.circle")
            }
            .help("How to install graphics, sound and network drivers")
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
            if DriverGuide.make(for: vm) != nil {
                Divider()
                Button {
                    showingDriverGuide.value = true
                } label: {
                    Label("How to Install Drivers…", systemImage: "questionmark.circle")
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
                size: 56,
                showGlassBackdrop: false
            )
            Text("\(vm.name) is powered off")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            MizuGlassContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        model.startVM(vm.id)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .padding(.horizontal, 8)
                    }
                    .mizuGlassButton()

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .transition(.scale(scale: 0.96).combined(with: .opacity))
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
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : MizuMotion.smooth, value: session.isConnected)
        .animation(reduceMotion ? nil : MizuMotion.quick, value: session.isMouseCaptured)
    }
}

private struct VMDisplayToolbarStatus: View {
    @ObservedObject var session: VMDisplaySession

    private var subtitle: String {
        guard session.isConnected else { return "Connecting…" }
        var text = "\(session.guestWidth) × \(session.guestHeight)"
        if session.retinaMode {
            text += " (Retina)"
        }
        if session.isMouseCaptured {
            text += " · Press ⌃⌥ to release mouse"
        } else if !session.isAbsolutePointer {
            text += " · Click or press ⌃⌥ to capture mouse"
        } else {
            text += " · Press ⌃⌥ to capture"
        }
        return text
    }

    var body: some View {
        WindowSubtitleSetter(subtitle: subtitle)
    }
}

private struct VMDisplayToolbarSessionControls: View {
    let vm: VMConfig
    @ObservedObject var session: VMDisplaySession
    @ObservedObject var model: AppModel

    var body: some View {
        Button {
            session.isMouseCaptured.toggle()
        } label: {
            Label(
                session.isMouseCaptured ? "Release Mouse (⌃⌥)" : "Capture Mouse (⌃⌥)",
                systemImage: session.isMouseCaptured ? "cursorarrow.click.badge.clock" : "cursorarrow.motionlines"
            )
        }
        .disabled(!session.isConnected)
        .help("Capture or Release Mouse (⌃⌥)")

        Menu {
            Picker("Scaling", selection: $session.scaleMode) {
                ForEach(DisplayScaleMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Toggle("Lock Aspect Ratio", isOn: $session.lockAspectRatio)
            Toggle("Retina Mode (HiDPI)", isOn: Binding(
                get: { session.retinaMode },
                set: { model.setRetinaMode(vm.id, enabled: $0) }
            ))
            Button("Fit Window to Guest (1:1)") {
                session.requestFitWindowToGuest(native1x: true)
            }
            if vm.dynamicResolution {
                Divider()
                Button("Match Window Resolution") {
                    if let win = NSApp.keyWindow {
                        let size = win.contentLayoutRect.size
                        session.requestExactGuestResize(canvasWidth: Int(size.width), canvasHeight: Int(size.height))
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
}
