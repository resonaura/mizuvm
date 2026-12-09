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

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if vm.utmSuspendedWarning {
                suspendedWarningBanner
            }

            Picker("", selection: $selectedTab.value) {
                ForEach(DetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 340)
            .padding(.top, 12)
            .padding(.bottom, 8)

            switch selectedTab.value {
            case .overview:
                overviewContent
            case .logs:
                logsContent
            }
        }
        .toolbar {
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
                        model.forceStopVM(vm.id)
                    } label: {
                        Label("Force Stop", systemImage: "stop.circle.fill")
                    }
                    .help("Force Terminate QEMU")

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

    private var headerBar: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(MizuTheme.accentColor(for: vm.osFamily, backend: vm.backend).opacity(0.18))
                    .frame(width: 44, height: 44)
                Image(systemName: vm.osFamily.sfSymbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(MizuTheme.accentColor(for: vm.osFamily, backend: vm.backend))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(vm.name)
                        .font(.title2.bold())
                    statusBadge
                    if vm.backend == .aero3d {
                        Label("Aero 3D Metal", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(MizuTheme.aeroCyan.opacity(0.18), in: Capsule())
                            .foregroundStyle(MizuTheme.aeroCyan)
                    }
                }
                Text(vm.notes.isEmpty ? "\(vm.osFamily.label) • \(vm.backend.label)" : vm.notes)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(MizuTheme.statusColor(for: state.status))
                .frame(width: 8, height: 8)
            Text(state.pid != nil ? "\(state.status.label) (PID \(state.pid!))" : state.status.label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }

    private var suspendedWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("This UTM VM currently has a saved suspended state")
                    .font(.callout.weight(.semibold))
                Text("Shut it down cleanly inside UTM (or Clear Saved State) before launching it here to avoid qcow2 snapshot conflicts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("I Shut It Down") {
                var cleared = vm
                cleared.utmSuspendedWarning = false
                model.updateVM(cleared)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
    }

    private var overviewContent: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroPreviewCard
                hardwareGrid
                mediaAndActionsCard
            }
            .padding(20)
        }
    }

    private var heroPreviewCard: some View {
        ZStack {
            if let shot = vm.screenshotPath, let nsImage = NSImage(contentsOfFile: shot) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(height: 230)
                    .clipped()
                    .overlay(Color.black.opacity(isRunning ? 0.18 : 0.35))
            } else {
                MizuTheme.heroGradient
                    .frame(height: 230)
                    .overlay(alignment: .center) {
                        VStack(spacing: 8) {
                            Image(systemName: vm.backend == .aero3d ? "sparkles.rectangle.stack.fill" : vm.osFamily.sfSymbol)
                                .font(.system(size: 46))
                                .foregroundStyle(.white.opacity(0.32))
                            Text(vm.osFamily.label)
                                .font(.headline)
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
            }

            VStack(spacing: 12) {
                Button {
                    if isRunning {
                        model.gracefulShutdownVM(vm.id)
                    } else {
                        model.startVM(vm.id)
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 68, height: 68)
                            .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 1.5))
                        Image(systemName: isRunning ? "power" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: isRunning ? 0 : 2)
                    }
                }
                .buttonStyle(.plain)
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)

                Text(isRunning ? "Running in QEMU Window • Click to Shut Down" : "Click to Boot \(vm.name)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.42), in: Capsule())
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        )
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
            infoTile("Audio & Network", "\(vm.audio.rawValue) • \(vm.network.rawValue) (\(vm.clipboardSharing ? "Clipboard ON" : "Clipboard OFF"))", icon: "network")
            infoTile("CD / DVD Drive", vm.cdromISOPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Empty (Click CD icon to mount)", icon: "opticaldisc")
        }
    }

    private func infoTile(_ title: String, _ value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MizuTheme.waterAccent)
                .frame(width: 24, height: 24)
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
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var mediaAndActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Quick Actions & Disk")
                    .font(.headline)
                Spacer()
                Button("Edit Settings…") {
                    model.editingVM = vm
                }
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: vm.diskPath)])
                } label: {
                    Label("Reveal Disk in Finder", systemImage: "folder")
                }

                Button {
                    let cmd = model.launchPreview(for: vm)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cmd, forType: .string)
                    model.showToast("Copied QEMU command to clipboard")
                } label: {
                    Label("Copy QEMU Command", systemImage: "doc.on.clipboard")
                }

                if isRunning {
                    Button {
                        model.resetVM(vm.id)
                    } label: {
                        Label("Reset VM", systemImage: "arrow.counterclockwise")
                    }
                }
                Spacer()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                Button("Copy Logs") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.logLines.joined(separator: "\n"), forType: .string)
                    model.showToast("Copied logs")
                }
                .controlSize(.small)
                Button("Clear") {
                    model.clearLogs(vm.id)
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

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
                    .padding(12)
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
