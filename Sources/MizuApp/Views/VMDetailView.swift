import AppKit
import MizuCore
import SwiftUI

struct VMDetailView: View {
    @EnvironmentObject var model: AppModel
    let vm: VMConfig

    @StateObject private var selectedTab = StateBox<DetailTab>(.overview)

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case logs = "Console"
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
                .frame(width: 210)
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
                    if vm.displayMode == .nativeWindow {
                        Button {
                            model.openDisplayWindow(vm.id)
                        } label: {
                            Label("Display", systemImage: "macwindow")
                        }
                        .help("Open VM Display Window")
                    }

                    Button {
                        model.gracefulShutdownVM(vm.id)
                    } label: {
                        Label("Shut Down", systemImage: "power")
                    }
                    .help("Shut Down")

                    Button {
                        model.sendCtrlAltDel(vm.id)
                    } label: {
                        Label("Ctrl+Alt+Del", systemImage: "keyboard")
                    }
                    .help("Send Ctrl+Alt+Del")

                    Button {
                        model.captureScreenshot(vm.id)
                    } label: {
                        Label("Screenshot", systemImage: "camera")
                    }
                    .help("Capture Screenshot")
                }

                cdMenu

                Button {
                    model.snapshotsVMId = vm.id
                } label: {
                    Label("Snapshots", systemImage: "clock.arrow.circlepath")
                }
                .disabled(!isRunning)
                .help("Live Snapshots")

                Button {
                    model.editingVM = vm
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .help("Settings")
            }
        }
    }

    private var suspendedWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(MizuTheme.warning)
            Text("Saved state active in UTM. Shut it down cleanly in UTM before launching here.")
                .font(.callout)
            Spacer()
            Button("Recheck") {
                if !model.syncExternalUtmStates() {
                    model.showToast("Still marked suspended in UTM")
                } else {
                    model.showToast("Updated UTM state")
                }
            }
            .mizuGlassButton()
            .controlSize(.small)

            Button("Clear Warning") {
                var cleared = vm
                cleared.utmSuspendedWarning = false
                if cleared.notes == UtmImporter.suspendedAutoNote {
                    cleared.notes = ""
                }
                model.updateVM(cleared)
            }
            .mizuGlassButton(tone: .warning)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .mizuGlassRoundedRect(cornerRadius: 12, variant: .regular, tint: MizuTheme.warning.opacity(0.16))
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private var overviewContent: some View {
        ScrollView {
            VStack(spacing: 20) {
                heroStageCard
                hardwareGrid
            }
            .padding(22)
        }
    }

    private var heroStageCard: some View {
        ZStack {
            if let shot = vm.screenshotPath, let nsImage = NSImage(contentsOfFile: shot) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(height: 290)
                    .clipped()
                    .overlay(
                        LinearGradient(
                            colors: [.black.opacity(0.45), .black.opacity(0.12), .black.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .mizuBackgroundExtension()
            } else {
                MizuTheme.heroGradient
                    .frame(height: 290)
                    .mizuBackgroundExtension()
            }

            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Button {
                        model.iconPickerVM = vm
                    } label: {
                        OSIconView(
                            iconName: vm.effectiveIconName,
                            fallbackSymbol: vm.osFamily.sfSymbol,
                            size: 46,
                            showGlassBackdrop: false
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Change Icon…")

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(vm.name)
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                                .onTapGesture(count: 2) {
                                    model.beginRenaming(vm.id)
                                }
                            Button {
                                model.beginRenaming(vm.id)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                            .help("Rename VM")
                        }
                        if !vm.notes.isEmpty {
                            Text(vm.notes)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if isRunning {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(MizuTheme.statusColor(for: state.status))
                                .frame(width: 8, height: 8)
                            Text(state.status.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .mizuGlassCapsule(.clear)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                Spacer()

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
                                Text(isRunning ? "Shut Down" : "Start")
                                    .font(.callout.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .mizuGlassCapsule(
                                .regular,
                                tint: isRunning ? MizuTheme.danger.opacity(0.55) : nil,
                                interactive: true
                            )
                        }
                        .buttonStyle(.plain)

                        if isRunning {
                            if vm.displayMode == .nativeWindow {
                                dockIconButton("macwindow", help: "Open Display Window") {
                                    model.openDisplayWindow(vm.id)
                                }
                            }
                            dockIconButton("stop.fill", help: "Force Stop", tint: MizuTheme.danger.opacity(0.45)) {
                                model.forceStopVM(vm.id)
                            }
                            dockIconButton("arrow.counterclockwise", help: "Reset") {
                                model.resetVM(vm.id)
                            }
                            dockIconButton("keyboard", help: "Ctrl+Alt+Del") {
                                model.sendCtrlAltDel(vm.id)
                            }
                            dockIconButton("camera.fill", help: "Screenshot") {
                                model.captureScreenshot(vm.id)
                            }
                        }
                    }
                }
                .padding(.bottom, 18)
            }
        }
        .frame(height: 290)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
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
                return "\(MizuTheme.formatBytes(stats.physicalBytes)) / \(MizuTheme.formatBytes(stats.virtualBytes)) • \(vm.diskBus.rawValue.uppercased())"
            }
            return "\(URL(fileURLWithPath: vm.diskPath).lastPathComponent) • \(vm.diskBus.rawValue.uppercased())"
        }()

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            infoTile("System", "\(vm.architecture.rawValue) • \(vm.cpuModel) • \(vm.cpuCores) cores", icon: "cpu")
            infoTile("Memory", "\(MizuTheme.formatMB(vm.memoryMB)) • \(vm.useHypervisor ? "HVF" : "\(vm.jitCacheMB) MB JIT")", icon: "memorychip")
            infoTile("Display", vm.backend == .aero3d ? "SVGA 3D (Metal) • \(vm.vramMB) MB" : "\(vm.display.rawValue) • \(vm.vramMB) MB", icon: "display")
            infoTile("Storage", diskLabel, icon: "internaldrive")
            infoTile("Audio & Network", "\(vm.audio.rawValue) • \(vm.network.rawValue)", icon: "network")
            infoTile("CD / DVD", vm.cdromISOPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Empty", icon: "opticaldisc")
        }
    }

    private func infoTile(_ title: String, _ value: String, icon: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.75)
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
                Section("ISOs") {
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
        .help("Mount or eject CD/DVD ISO")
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
                        Button("Copy Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.launchPreview(for: vm), forType: .string)
                            model.showToast("Copied QEMU command")
                        }
                        .mizuGlassButton()
                        .controlSize(.small)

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
                            Text("Start the VM to view live QEMU and DXVK logs.")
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
