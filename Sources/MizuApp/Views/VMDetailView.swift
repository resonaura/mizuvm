import AppKit
import MizuCore
import SwiftUI

struct VMDetailView: View {
    @EnvironmentObject var model: AppModel
    let vm: VMConfig

    @StateObject private var selectedTab = StateBox<DetailTab>(.overview)

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case logs = "Console & DXVK Logs"
        var id: String { rawValue }
    }

    private var state: VMRuntimeState {
        model.runtimeState(for: vm.id)
    }

    private var isRunning: Bool {
        state.status == .running || state.status == .starting || state.status == .stopping
    }

    private var accent: Color {
        MizuTheme.accentColor(for: vm.osFamily, backend: vm.backend)
    }

    var body: some View {
        VStack(spacing: 0) {
            if vm.utmSuspendedWarning {
                suspendedWarningBanner
            }

            switch selectedTab.value {
            case .overview:
                overviewContent
            case .logs:
                logsContent
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("", selection: $selectedTab.value) {
                    ForEach(DetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 270)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if !isRunning {
                    Button {
                        model.startVM(vm.id)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .help("Start Virtual Machine")
                } else {
                    Button {
                        model.gracefulShutdownVM(vm.id)
                    } label: {
                        Label("Shut Down", systemImage: "power")
                    }
                    .help("Graceful ACPI Shut Down")

                    Button {
                        model.sendCtrlAltDel(vm.id)
                    } label: {
                        Label("Ctrl+Alt+Del", systemImage: "keyboard")
                    }
                    .help("Send Ctrl+Alt+Del via QMP")

                    Button {
                        model.captureScreenshot(vm.id)
                    } label: {
                        Label("Screenshot", systemImage: "camera")
                    }
                    .help("Capture Live VM Screenshot via QMP")
                }

                cdMenu

                Button {
                    model.snapshotsVMId = vm.id
                } label: {
                    Label("Snapshots", systemImage: "clock.arrow.circlepath")
                }
                .disabled(!isRunning)
                .help("Live Snapshots (available while running)")

                Button {
                    model.editingVM = vm
                } label: {
                    Label("Edit", systemImage: "slider.horizontal.3")
                }
                .help("Edit VM Settings")
            }
        }
    }

    private var suspendedWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("This UTM VM currently has a saved suspended state")
                    .font(.callout.weight(.semibold))
                Text("Shut it down cleanly inside UTM (or Clear Saved State) before launching here to avoid qcow2 snapshot conflicts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("I Shut It Down") {
                var cleared = vm
                cleared.utmSuspendedWarning = false
                model.updateVM(cleared)
            }
            .mizuGlassButton()
            .controlSize(.small)
        }
        .padding(12)
        .mizuGlassRoundedRect(cornerRadius: 12, variant: .regular, tint: .orange.opacity(0.22))
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    private var overviewContent: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroStageCard
                hardwareGrid
                mediaAndActionsCard
            }
            .padding(20)
        }
    }

    private var heroStageCard: some View {
        ZStack {
            // Backdrop: real screenshot or mizu Aero glass gradient
            if let shot = vm.screenshotPath, let nsImage = NSImage(contentsOfFile: shot) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(height: 270)
                    .clipped()
                    .overlay(
                        LinearGradient(
                            colors: [.black.opacity(0.55), .black.opacity(0.18), .black.opacity(0.62)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .mizuBackgroundExtension()
            } else {
                MizuTheme.heroGradient
                    .frame(height: 270)
                    .overlay {
                        Circle()
                            .fill(MizuTheme.aeroCyan.opacity(0.22))
                            .frame(width: 240, height: 240)
                            .blur(radius: 46)
                            .offset(x: -140, y: -50)
                    }
                    .mizuBackgroundExtension()
            }

            VStack(spacing: 0) {
                // Top OS identity header floating on glass
                HStack(alignment: .center, spacing: 14) {
                    OSIconView(
                        iconName: vm.effectiveIconName,
                        fallbackSymbol: vm.osFamily.sfSymbol,
                        accent: accent,
                        size: 54,
                        showGlassBackdrop: true
                    )
                    .mizuGlassRoundedRect(cornerRadius: 14, variant: .clear)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(vm.name)
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                            if vm.backend == .aero3d {
                                Label("Aero 3D Metal", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .mizuGlassCapsule(.regular, tint: MizuTheme.aeroCyan.opacity(0.42))
                            }
                        }
                        Text(vm.notes.isEmpty ? "\(vm.osFamily.label) • \(vm.backend.label)" : vm.notes)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(MizuTheme.statusColor(for: state.status))
                            .frame(width: 8, height: 8)
                        Text(state.pid != nil ? "\(state.status.label) • PID \(state.pid!)" : state.status.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .mizuGlassCapsule(.clear)
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)

                Spacer()

                // Floating Liquid Glass Control Dock (elements morph inside GlassEffectContainer)
                MizuGlassContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            if isRunning {
                                model.gracefulShutdownVM(vm.id)
                            } else {
                                model.startVM(vm.id)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isRunning ? "power" : "play.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(isRunning ? "Shut Down" : "Start \(vm.osFamily.label)")
                                    .font(.callout.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .mizuGlassCapsule(
                                .regular,
                                tint: isRunning ? Color.red.opacity(0.55) : accent.opacity(0.65),
                                interactive: true
                            )
                        }
                        .buttonStyle(.plain)

                        if isRunning {
                            dockIconButton("stop.fill", help: "Force Stop", tint: .red.opacity(0.35)) {
                                model.forceStopVM(vm.id)
                            }
                            dockIconButton("arrow.counterclockwise", help: "Reset VM") {
                                model.resetVM(vm.id)
                            }
                            dockIconButton("keyboard", help: "Send Ctrl+Alt+Del") {
                                model.sendCtrlAltDel(vm.id)
                            }
                            dockIconButton("camera.fill", help: "Capture Screenshot") {
                                model.captureScreenshot(vm.id)
                            }
                            dockIconButton("clock.arrow.circlepath", help: "Live Snapshots") {
                                model.snapshotsVMId = vm.id
                            }
                        } else {
                            dockIconButton("slider.horizontal.3", help: "Edit VM Settings") {
                                model.editingVM = vm
                            }
                        }
                    }
                }
                .padding(.bottom, 18)
            }
        }
        .frame(height: 270)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }

    private func dockIconButton(_ symbol: String, help: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .mizuGlassCircle(.regular, tint: tint, interactive: true)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var hardwareGrid: some View {
        let stats = model.diskStatsCache[vm.id]
        let diskLabel: String = {
            if let stats {
                return "\(MizuTheme.formatBytes(stats.physicalBytes)) / \(MizuTheme.formatBytes(stats.virtualBytes)) (\(vm.diskBus.rawValue.uppercased()))"
            }
            return "\(URL(fileURLWithPath: vm.diskPath).lastPathComponent) (\(vm.diskBus.rawValue.uppercased()))"
        }()

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            infoTile("Architecture & CPU", "\(vm.architecture.rawValue) • \(vm.cpuModel) • \(vm.cpuCores) core(s)\(vm.forceMulticore && vm.cpuCores > 1 ? " (MTTCG)" : "")", icon: "cpu")
            infoTile("Memory & JIT Cache", "\(MizuTheme.formatMB(vm.memoryMB)) RAM • \(vm.useHypervisor ? "Apple HVF" : "\(vm.jitCacheMB) MB TCG JIT")", icon: "memorychip")
            infoTile("Graphics", vm.backend == .aero3d ? "VMVGA 3D (vGPU\(vm.vgpuGeneration), \(vm.vramMB) MB) → Metal" : "\(vm.display.rawValue) (\(vm.vramMB) MB)", icon: "display")
            infoTile("Storage", diskLabel, icon: "internaldrive")
            infoTile("Audio & Network", "\(vm.audio.rawValue) • \(vm.network.rawValue) • \(vm.clipboardSharing ? "Clipboard ON" : "Clipboard OFF")", icon: "network")
            infoTile("CD / DVD Drive", vm.cdromISOPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Empty (Mount via CD menu)", icon: "opticaldisc")
        }
    }

    private func infoTile(_ title: String, _ value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 28, height: 28)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
        )
    }

    private var mediaAndActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quick Actions & Storage")
                    .font(.headline)
                Spacer()
                Text(URL(fileURLWithPath: vm.diskPath).lastPathComponent)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            MizuGlassContainer(spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: vm.diskPath)])
                    } label: {
                        Label("Reveal Disk", systemImage: "folder")
                    }
                    .mizuGlassButton()

                    Button {
                        let cmd = model.launchPreview(for: vm)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        model.showToast("Copied QEMU command to clipboard")
                    } label: {
                        Label("Copy QEMU Command", systemImage: "doc.on.clipboard")
                    }
                    .mizuGlassButton()

                    Button {
                        model.editingVM = vm
                    } label: {
                        Label("Configure Hardware", systemImage: "slider.horizontal.3")
                    }
                    .mizuGlassButton()

                    Spacer()
                }
                .controlSize(.small)
            }
        }
        .padding(15)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
        )
    }

    private var cdMenu: some View {
        Menu {
            if let current = vm.cdromISOPath {
                Text("Mounted: \(URL(fileURLWithPath: current).lastPathComponent)")
                Button("Eject CD / ISO") {
                    model.changeCD(vmId: vm.id, isoPath: nil)
                }
                Divider()
            }
            if !model.discoveredISOs.isEmpty {
                Section("Detected Driver & Haus ISOs") {
                    ForEach(model.discoveredISOs) { iso in
                        Button("\(iso.name) (\(MizuTheme.formatBytes(iso.sizeBytes)))") {
                            model.changeCD(vmId: vm.id, isoPath: iso.path)
                        }
                    }
                }
                Divider()
            }
            Button("Browse for ISO…") {
                if let path = FilePicker.pickFile(title: "Choose ISO Image", extensions: ["iso"]) {
                    model.changeCD(vmId: vm.id, isoPath: path)
                }
            }
        } label: {
            Label("CD/ISO", systemImage: vm.cdromISOPath == nil ? "opticaldisc" : "opticaldisc.fill")
        }
        .help("Mount, hot-swap, or eject CD/DVD ISO")
    }

    private var logsContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(state.logLines.count) lines")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                MizuGlassContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button("Copy Logs") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(state.logLines.joined(separator: "\n"), forType: .string)
                            model.showToast("Copied logs")
                        }
                        .mizuGlassButton()
                        .controlSize(.small)

                        Button("Clear") {
                            model.clearLogs(vm.id)
                        }
                        .mizuGlassButton()
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if state.logLines.isEmpty {
                            Text("No QEMU output yet. Start the VM to inspect live QEMU, DXVK, and MoltenVK logs.")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding()
                        } else {
                            ForEach(Array(state.logLines.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                        }
                    }
                    .padding(14)
                }
                .onChange(of: state.logLines.count) { _, newCount in
                    if newCount > 0 {
                        proxy.scrollTo(newCount - 1, anchor: .bottom)
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}
