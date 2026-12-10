import AppKit
import MizuCore
import SwiftUI

struct VMDetailView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let vm: VMConfig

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
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            ZStack {
                switch model.detailTab {
                case .overview:
                    overviewContent
                        .transition(.opacity)
                case .logs:
                    logsContent
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : MizuMotion.smooth, value: model.detailTab)
        }
        .animation(reduceMotion ? nil : MizuMotion.layout, value: vm.utmSuspendedWarning)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $model.detailTab) {
                    ForEach(VMDetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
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

                if DriverGuide.make(for: vm) != nil {
                    Button {
                        model.driverGuideVMId = vm.id
                    } label: {
                        Label("Guest Drivers", systemImage: "wrench.and.screwdriver")
                    }
                    .help("How to install graphics, sound and network drivers")
                }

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
        VStack(spacing: 16) {
            heroStageCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            hardwareGrid
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var heroStageCard: some View {
        let shotVersion = model.screenshotVersions[vm.id] ?? 0
        let heroImage = model.heroImage(for: vm)
        let hasImage = heroImage != nil
        let titleColor: Color = hasImage ? .white : .primary
        let subtitleColor: Color = hasImage ? .white.opacity(0.80) : .secondary

        return ZStack {
            ProgressiveBlurHero(image: heroImage, transitionKey: "\(vm.id.uuidString)-\(vm.screenshotPath ?? "")-\(shotVersion)")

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
                                .foregroundStyle(titleColor)
                                .shadow(color: hasImage ? .black.opacity(0.40) : .clear, radius: 6, y: 2)
                                .onTapGesture(count: 2) {
                                    model.beginRenaming(vm.id)
                                }
                            Button {
                                model.beginRenaming(vm.id)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(subtitleColor)
                            }
                            .buttonStyle(.plain)
                            .help("Rename VM")
                        }
                        if !vm.notes.isEmpty {
                            Text(vm.notes)
                                .font(.caption)
                                .foregroundStyle(subtitleColor)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 12)

                    MizuGlassContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            if isRunning {
                                Group {
                                    if vm.displayMode == .nativeWindow {
                                        dockIconButton("macwindow", help: "Open Display Window", fg: titleColor) {
                                            model.openDisplayWindow(vm.id)
                                        }
                                    }
                                    dockIconButton("camera.fill", help: "Screenshot", fg: titleColor) {
                                        model.captureScreenshot(vm.id)
                                    }
                                    dockIconButton("keyboard", help: "Ctrl+Alt+Del", fg: titleColor) {
                                        model.sendCtrlAltDel(vm.id)
                                    }
                                    dockIconButton("arrow.counterclockwise", help: "Reset", fg: titleColor) {
                                        model.resetVM(vm.id)
                                    }
                                    dockIconButton("stop.fill", help: "Force Stop", fg: .white, tint: MizuTheme.danger) {
                                        model.forceStopVM(vm.id)
                                    }
                                }
                                .transition(.scale(scale: 0.90).combined(with: .opacity))
                            }

                            Button {
                                if isRunning {
                                    model.gracefulShutdownVM(vm.id)
                                } else {
                                    model.startVM(vm.id)
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    if isRunning {
                                        StatusPulseDot(status: state.status, size: 7)
                                    } else {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 12, weight: .bold))
                                    }
                                    Text(isRunning ? "Shut Down" : "Start")
                                        .font(.callout.weight(.semibold))
                                }
                                .foregroundStyle(isRunning ? .white : titleColor)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .mizuGlassCapsule(
                                    .regular,
                                    tint: isRunning ? MizuTheme.danger : nil,
                                    interactive: true
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        .animation(reduceMotion ? nil : MizuMotion.layout, value: isRunning)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                Spacer()
            }
        }
        .frame(minHeight: 220, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
        )
    }

    private func dockIconButton(_ symbol: String, help: String, fg: Color, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(fg)
                .frame(width: 34, height: 34)
                .mizuGlassCircle(.regular, tint: tint, interactive: true)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var hardwareGrid: some View {
        let stats = model.diskStatsCache[vm.id]
        let diskLabel: String = {
            if let stats {
                return "\(MizuTheme.formatBytes(stats.physicalBytes)) / \(MizuTheme.formatBytes(stats.virtualBytes)) • \(vm.diskBus.shortName)"
            }
            return "\(URL(fileURLWithPath: vm.diskPath).lastPathComponent) • \(vm.diskBus.shortName)"
        }()

        let isNativeHvf = vm.useHypervisor && vm.architecture.canVirtualizeOnCurrentHost
        let accelLabel = isNativeHvf ? "HVF" : "\(vm.jitCacheMB) MB JIT"
        let fwTag = vm.useUEFI ? " • UEFI" : ""

        let retinaTag = vm.retinaMode ? " • Retina" : ""
        let dispDesc = vm.backend == .aero3d
            ? "SVGA 3D (Metal) • \(vm.vramMB) MB\(retinaTag)"
            : "\(vm.display.shortName) • \(vm.vramMB) MB\(retinaTag)"

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            infoTile("System", "\(vm.architecture.displayName) • \(vm.cpuModel) • \(vm.cpuCores) cores\(fwTag)", icon: "cpu")
            infoTile("Memory", "\(MizuTheme.formatMB(vm.memoryMB)) • \(accelLabel)", icon: "memorychip")
            infoTile("Display", dispDesc, icon: "display")
            infoTile("Storage", diskLabel, icon: "internaldrive")
            infoTile("Audio & Network", "\(vm.audio.shortName) • \(vm.network.shortName)", icon: "network")
            infoTile("CD / DVD", vm.cdromISOPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Empty", icon: "opticaldisc")
        }
    }

    private func infoTile(_ title: String, _ value: String, icon: String) -> some View {
        GroupBox {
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
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .mizuNumericContentTransition()
                        .animation(reduceMotion ? nil : MizuMotion.quick, value: value)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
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
            if DriverGuide.make(for: vm) != nil {
                Divider()
                Button {
                    model.driverGuideVMId = vm.id
                } label: {
                    Label("How to Install Drivers…", systemImage: "wrench.and.screwdriver")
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
                .mizuOnChange(of: state.logLines.count) { newCount in
                    if newCount > 0 {
                        proxy.scrollTo(newCount - 1, anchor: .bottom)
                    }
                }
            }
            .background(MizuColors.quaternaryFill)
        }
    }
}
