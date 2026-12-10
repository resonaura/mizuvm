import MizuCore
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case system = "System"
    case display = "Display & 3D"
    case drives = "Drives"
    case devices = "Audio & Net"
    case advanced = "QEMU Command"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "info.circle"
        case .system: return "cpu"
        case .display: return "display"
        case .drives: return "internaldrive"
        case .devices: return "network"
        case .advanced: return "terminal"
        }
    }
}

struct VMSettingsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var draftBox: StateBox<VMConfig>
    @StateObject private var selectedSection = StateBox<SettingsSection>(.general)
    @StateObject private var showingIconPicker = StateBox<Bool>(false)

    init(config: VMConfig) {
        _draftBox = StateObject(wrappedValue: StateBox(config))
    }

    private var draft: VMConfig { draftBox.value }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings — \(draft.name)")
                    .font(.title3.bold())
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { dismiss() }
                    .mizuGlassButton()
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.updateVM(draftBox.value)
                    model.showToast("Saved settings for \(draftBox.value.name)")
                    dismiss()
                }
                .mizuGlassButton()
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider()

            HStack(spacing: 0) {
                List(selection: Binding<SettingsSection?>(
                    get: { selectedSection.value },
                    set: { if let v = $0 { selectedSection.value = v } }
                )) {
                    ForEach(SettingsSection.allCases) { section in
                        Label(section.rawValue, systemImage: section.symbol)
                            .tag(section)
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 176)

                Divider()

                ZStack {
                    switch selectedSection.value {
                    case .general: generalTab.transition(.opacity)
                    case .system: systemTab.transition(.opacity)
                    case .display: displayTab.transition(.opacity)
                    case .drives: drivesTab.transition(.opacity)
                    case .devices: devicesTab.transition(.opacity)
                    case .advanced: advancedTab.transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? nil : MizuMotion.quick, value: selectedSection.value)
            }
        }
        .frame(width: 740, height: 540)
        .sheet(isPresented: $showingIconPicker.value) {
            IconPickerSheet(
                title: draft.name,
                fallbackSymbol: draft.osFamily.sfSymbol,
                defaultIconName: draft.osFamily.defaultIconName,
                currentIcon: draft.iconName
            ) { chosen in
                draftBox.value.iconName = chosen
            }
        }
    }

    private var generalTab: some View {
        Form {
            Section("Identity & Icon") {
                TextField("Name", text: $draftBox.value.name)

                HStack(spacing: 14) {
                    Button {
                        showingIconPicker.value = true
                    } label: {
                        OSIconView(
                            iconName: draft.effectiveIconName,
                            fallbackSymbol: draft.osFamily.sfSymbol,
                            size: 48,
                            showGlassBackdrop: true
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Choose Icon…")

                    HStack(spacing: 8) {
                        Button("Browse Icons…") {
                            showingIconPicker.value = true
                        }
                        .mizuGlassButton()
                        .controlSize(.small)

                        Button("Custom Image…") {
                            if let path = FilePicker.pickFile(
                                title: "Choose Custom OS Icon",
                                extensions: OSIconStore.supportedCustomExtensions
                            ) {
                                draftBox.value.iconName = path
                            }
                        }
                        .mizuGlassButton()
                        .controlSize(.small)
                    }
                    Spacer(minLength: 0)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(OSIconStore.featuredIconNames, id: \.self) { icon in
                            let selected = draft.effectiveIconName.caseInsensitiveCompare(icon) == .orderedSame
                            Button {
                                draftBox.value.iconName = icon
                            } label: {
                                OSIconView(
                                    iconName: icon,
                                    fallbackSymbol: "desktopcomputer",
                                    size: 34,
                                    showGlassBackdrop: true
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(selected ? Color.primary : .clear, lineWidth: 2)
                                )
                            }
                            .buttonStyle(.plain)
                            .help(icon)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Platform") {
                Picker("OS Family", selection: $draftBox.value.osFamily) {
                    ForEach(VMOSFamily.allCases) { fam in
                        Text(fam.label).tag(fam)
                    }
                }
                .mizuOnChange(of: draftBox.value.osFamily) { newFam in
                    draftBox.value.iconName = newFam.defaultIconName
                }
                Picker("Execution Backend", selection: $draftBox.value.backend) {
                    ForEach(VMBackend.allCases) { b in
                        Text(b.label).tag(b)
                    }
                }
                .mizuOnChange(of: draftBox.value.backend) { newBackend in
                    if newBackend == .aero3d {
                        if draftBox.value.architecture == .aarch64 {
                            draftBox.value.architecture = .x86_64
                        }
                        draftBox.value.machine = .pc
                        draftBox.value.display = .vmvga
                    } else if draftBox.value.display == .vmvga {
                        draftBox.value.display = .stdVGA
                    }
                }
                TextField("Notes", text: $draftBox.value.notes)
                Toggle("Local RTC time (Recommended for Windows)", isOn: $draftBox.value.rtcLocalTime)
                if draft.utmSuspendedWarning {
                    Toggle("UTM Suspended State Warning (clear once shut down in UTM)", isOn: $draftBox.value.utmSuspendedWarning)
                }
            }
        }
        .mizuGroupedForm()
    }

    private var systemTab: some View {
        let hostMem = RuntimeLocator.hostMemoryMB()
        return Form {
            Section("Processor") {
                Picker("Architecture", selection: $draftBox.value.architecture) {
                    ForEach(VMArchitecture.allCases) { arch in
                        Text(arch.label).tag(arch)
                    }
                }
                Picker("Machine Type", selection: $draftBox.value.machine) {
                    ForEach(VMMachine.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                TextField("CPU Model", text: $draftBox.value.cpuModel)
                Stepper("CPU Cores: \(draft.cpuCores)", value: $draftBox.value.cpuCores, in: 1...max(1, RuntimeLocator.hostCoreCount()))
                Toggle("Force Multicore TCG (MTTCG — NT/XP/Vista/7+)", isOn: $draftBox.value.forceMulticore)
                Toggle("UEFI Firmware (EDK2 — Windows 10/11 & ARM64)", isOn: $draftBox.value.useUEFI)
                if draft.architecture.canVirtualizeOnCurrentHost {
                    Toggle("Apple Hypervisor (HVF — Native Speed)", isOn: $draftBox.value.useHypervisor)
                }
            }

            Section("Memory (Host: \(MizuTheme.formatMB(hostMem)))") {
                HStack {
                    Text("RAM")
                    Slider(
                        value: Binding(
                            get: { Double(draftBox.value.memoryMB) },
                            set: { draftBox.value.memoryMB = Int($0) }
                        ),
                        in: 32...Double(min(8192, max(1024, hostMem - 2048))),
                        step: 32
                    )
                    Text(MizuTheme.formatMB(draft.memoryMB))
                        .monospacedDigit()
                        .frame(width: 72, alignment: .trailing)
                }
                HStack {
                    Text("TCG JIT Cache")
                    Slider(
                        value: Binding(
                            get: { Double(draftBox.value.jitCacheMB) },
                            set: { draftBox.value.jitCacheMB = Int($0) }
                        ),
                        in: 64...1024,
                        step: 64
                    )
                    Text("\(draft.jitCacheMB) MB")
                        .monospacedDigit()
                        .frame(width: 72, alignment: .trailing)
                }
            }
        }
        .mizuGroupedForm()
    }

    private var displayTab: some View {
        Form {
            Section("Window & Graphics") {
                Picker("Display Window", selection: $draftBox.value.displayMode) {
                    ForEach(VMDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                Picker("Display Adapter", selection: $draftBox.value.display) {
                    ForEach(VMDisplayHardware.allCases) { gpu in
                        Text(gpu.label).tag(gpu)
                    }
                }
                .mizuOnChange(of: draftBox.value.display) { newGpu in
                    if newGpu == .vmvga {
                        draftBox.value.backend = .aero3d
                    }
                }

                HStack {
                    Text("Video RAM (VRAM)")
                    Slider(
                        value: Binding(
                            get: { Double(draftBox.value.vramMB) },
                            set: { draftBox.value.vramMB = Int($0) }
                        ),
                        in: 16...512,
                        step: 16
                    )
                    Text("\(draft.vramMB) MB")
                        .monospacedDigit()
                        .frame(width: 68, alignment: .trailing)
                }
            }

            if draft.backend == .aero3d {
                Section("Aero 3D (Metal GPU)") {
                    Stepper("SVGA3D vGPU Generation: \(draft.vgpuGeneration)", value: $draftBox.value.vgpuGeneration, in: 8...10)
                    Toggle("Dynamic Window Auto-Resize (VMVGA_DYNAMIC_RES)", isOn: $draftBox.value.dynamicResolution)
                    Text("Routes guest Direct3D 9 / OpenGL through DXVK + MoltenVK onto Apple Metal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .mizuGroupedForm()
    }

    private var drivesTab: some View {
        Form {
            Section("Primary Disk") {
                HStack {
                    TextField("Disk Path", text: $draftBox.value.diskPath)
                    Button("Browse…") {
                        if let path = FilePicker.pickFile(title: "Select Disk Image", extensions: ["qcow2", "img", "raw"]) {
                            draftBox.value.diskPath = path
                        }
                    }
                }
                Picker("Disk Controller", selection: $draftBox.value.diskBus) {
                    ForEach(VMDiskBus.allCases) { bus in
                        Text(bus.label).tag(bus)
                    }
                }
            }

            Section("CD / DVD Drive") {
                HStack {
                    TextField(
                        "ISO Path",
                        text: Binding(
                            get: { draftBox.value.cdromISOPath ?? "" },
                            set: { draftBox.value.cdromISOPath = $0.isEmpty ? nil : $0 }
                        )
                    )
                    Button("Browse…") {
                        if let path = FilePicker.pickFile(title: "Select ISO Image", extensions: ["iso"]) {
                            draftBox.value.cdromISOPath = path
                        }
                    }
                    if draft.cdromISOPath != nil {
                        Button("Eject") { draftBox.value.cdromISOPath = nil }
                    }
                }
                Toggle("Boot from CD-ROM first (for OS installation)", isOn: $draftBox.value.bootFromCD)
            }

            Section("Extra Disks (\(draft.extraDrives.count))") {
                ForEach(draft.extraDrives) { extra in
                    HStack {
                        Text(URL(fileURLWithPath: extra.path).lastPathComponent)
                            .lineLimit(1)
                        Spacer()
                        Text(extra.bus.rawValue.uppercased())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            draftBox.value.extraDrives.removeAll { $0.id == extra.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button {
                    if let path = FilePicker.pickFile(title: "Add Secondary Disk", extensions: ["qcow2", "img", "raw"]) {
                        draftBox.value.extraDrives.append(VMExtraDrive(path: path, bus: .ide, readOnly: false))
                    }
                } label: {
                    Label("Add Secondary Disk…", systemImage: "plus")
                }
            }
        }
        .mizuGroupedForm()
    }

    private var devicesTab: some View {
        Form {
            Section("Audio & Network") {
                Picker("Audio Hardware", selection: $draftBox.value.audio) {
                    ForEach(VMAudioHardware.allCases) { a in
                        Text(a.label).tag(a)
                    }
                }
                Picker("Network Adapter", selection: $draftBox.value.network) {
                    ForEach(VMNetworkHardware.allCases) { n in
                        Text(n.label).tag(n)
                    }
                }
                HStack {
                    TextField("MAC Address", text: $draftBox.value.macAddress)
                    Button("Randomize") {
                        draftBox.value.macAddress = VMConfig.randomMacAddress()
                    }
                }
            }

            Section("Input & Integration") {
                Toggle("USB Tablet (Seamless Mouse Pointer)", isOn: $draftBox.value.usbTablet)
                Toggle("SPICE Clipboard Sharing (virtio-serial + vdagent)", isOn: $draftBox.value.clipboardSharing)
            }
        }
        .mizuGroupedForm()
    }

    private var advancedTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Additional QEMU Arguments")
                .font(.headline)
            TextField("e.g. -snapshot -d guest_errors", text: $draftBox.value.extraQemuArgs)
                .textFieldStyle(.roundedBorder)

            Text("Effective QEMU Command Preview")
                .font(.headline)
            ScrollView {
                Text(model.launchPreview(for: draft))
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(MizuColors.quaternaryFill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75))
        }
        .padding(18)
    }
}
