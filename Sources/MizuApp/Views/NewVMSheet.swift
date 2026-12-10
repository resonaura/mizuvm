import Combine
import MizuCore
import SwiftUI

enum VMExecutionMode: String, CaseIterable, Identifiable {
    case virtualize = "Virtualize"
    case emulate = "Emulate"
    var id: String { rawValue }
}

@MainActor
private final class NewVMFormState: ObservableObject {
    @Published var executionMode: VMExecutionMode = .emulate
    @Published var selectedPresetId: String = "vista-aero"
    @Published var architecture: VMArchitecture = .x86_64
    @Published var useAero3D: Bool = true
    @Published var useUEFI: Bool = false
    @Published var name: String = "Windows Vista"
    @Published var customIconName: String?
    @Published var showingIconPicker: Bool = false
    @Published var diskMode: DiskMode = .createNew
    @Published var diskSizeGB: Int = 24
    @Published var existingDiskPath: String = ""
    @Published var selectedISOPath: String = ""
    @Published var selectedFloppyPath: String = ""
    @Published var bootFromCD: Bool = true
    @Published var isCreating: Bool = false

    enum DiskMode: String, CaseIterable, Identifiable {
        case createNew = "Create New qcow2 Disk"
        case useExisting = "Use Existing Disk Image"
        var id: String { rawValue }
    }

    var filteredPresets: [VMPreset] {
        switch executionMode {
        case .virtualize:
            return VMPreset.all.filter { $0.supportsVirtualization() }
        case .emulate:
            return VMPreset.all
        }
    }

    var availableArchitectures: [VMArchitecture] {
        let supported = selectedPreset.supportedArchitectures
        if executionMode == .virtualize {
            let native = supported.filter { $0.canVirtualizeOnCurrentHost }
            return native.isEmpty ? supported : native
        }
        return supported
    }

    var selectedPreset: VMPreset {
        let list = filteredPresets
        return list.first { $0.id == selectedPresetId } ?? list.first ?? VMPreset.all[0]
    }

    func applyPresetDefaults(aeroAvailable: Bool, recommendedDriverISO: String?) {
        let preset = selectedPreset
        if !availableArchitectures.contains(architecture) {
            architecture = availableArchitectures.first ?? preset.defaultArchitecture
        }
        name = preset.title
        diskSizeGB = preset.defaultDiskGB
        useAero3D = aeroAvailable && preset.supportsAero3D && architecture != .aarch64 && executionMode == .emulate
        useUEFI = (architecture == .aarch64) || preset.osFamily == .windows11 || preset.osFamily == .windows10
        if selectedISOPath.isEmpty, let rec = recommendedDriverISO {
            selectedISOPath = rec
            bootFromCD = false
        }
    }
}

struct NewVMSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @StateObject private var form = NewVMFormState()

    private var hostSummary: String {
        VMArchitecture.hostArchitecture == .aarch64
            ? "Apple Silicon (ARM64 HVF)"
            : "Intel Mac (x86_64 HVF)"
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            Form {
                executionModeSection
                presetSection
                storageSection
                mediaSection
            }
            .mizuGroupedForm()
        }
        .frame(width: 640, height: 610)
        .onAppear {
            form.applyPresetDefaults(
                aeroAvailable: model.aeroRuntime != nil,
                recommendedDriverISO: model.store.recommendedDriverISO(for: form.selectedPreset.osFamily)
            )
        }
        .sheet(isPresented: $form.showingIconPicker) {
            IconPickerSheet(
                title: form.name.isEmpty ? "New VM" : form.name,
                fallbackSymbol: form.selectedPreset.osFamily.sfSymbol,
                defaultIconName: form.selectedPreset.osFamily.defaultIconName,
                currentIcon: form.customIconName
            ) { chosen in
                form.customIconName = chosen
            }
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("New Virtual Machine")
                    .font(.title3.bold())
                Text("Host: \(hostSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .mizuGlassButton()
                .keyboardShortcut(.cancelAction)
            Button(form.isCreating ? "Creating…" : "Create VM") {
                createVM()
            }
            .mizuGlassButton()
            .disabled(
                form.isCreating
                    || form.name.trimmingCharacters(in: .whitespaces).isEmpty
                    || (form.diskMode == .useExisting && form.existingDiskPath.isEmpty)
            )
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private var executionModeSection: some View {
        Section("Execution Mode") {
            HStack(spacing: 12) {
                modeCard(
                    mode: .virtualize,
                    symbol: "bolt.fill",
                    title: "Virtualize",
                    detail: VMArchitecture.hostArchitecture == .aarch64
                        ? "Native Apple Hypervisor (ARM64 — Win 10/11 ARM, Linux)"
                        : "Native Apple Hypervisor (x86/x64 — Win 3.11–11, Linux)"
                )
                modeCard(
                    mode: .emulate,
                    symbol: "cpu",
                    title: "Emulate",
                    detail: "QEMU TCG + Aero 3D Metal for any architecture (Win 3.11–11)"
                )
            }
            .padding(.vertical, 2)
        }
    }

    private func modeCard(mode: VMExecutionMode, symbol: String, title: String, detail: String) -> some View {
        let selected = form.executionMode == mode
        return Button {
            guard form.executionMode != mode else { return }
            form.executionMode = mode
            if !form.filteredPresets.contains(where: { $0.id == form.selectedPresetId }),
               let first = form.filteredPresets.first {
                form.selectedPresetId = first.id
            }
            form.applyPresetDefaults(
                aeroAvailable: model.aeroRuntime != nil,
                recommendedDriverISO: model.store.recommendedDriverISO(for: form.selectedPreset.osFamily)
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selected ? .primary : .secondary)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.primary)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MizuColors.quaternaryFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.primary : Color(nsColor: .separatorColor), lineWidth: selected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private var presetSection: some View {
        Section("Operating System & Architecture") {
            HStack(spacing: 12) {
                Button {
                    form.showingIconPicker = true
                } label: {
                    OSIconView(
                        iconName: form.customIconName ?? form.selectedPreset.osFamily.defaultIconName,
                        fallbackSymbol: form.selectedPreset.osFamily.sfSymbol,
                        size: 46,
                        showGlassBackdrop: true
                    )
                }
                .buttonStyle(.plain)
                .help("Choose Icon…")

                VStack(alignment: .leading, spacing: 4) {
                    Picker("Operating System", selection: $form.selectedPresetId) {
                        ForEach(form.filteredPresets) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                    }
                    .mizuOnChange(of: form.selectedPresetId) { _ in
                        form.selectedISOPath = ""
                        form.applyPresetDefaults(
                            aeroAvailable: model.aeroRuntime != nil,
                            recommendedDriverISO: model.store.recommendedDriverISO(for: form.selectedPreset.osFamily)
                        )
                    }
                    Text(form.selectedPreset.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if form.availableArchitectures.count > 1 {
                Picker("Architecture", selection: $form.architecture) {
                    ForEach(form.availableArchitectures) { arch in
                        Text(arch.shortLabel).tag(arch)
                    }
                }
                .pickerStyle(.segmented)
                .mizuOnChange(of: form.architecture) { newArch in
                    if newArch == .aarch64 {
                        form.useAero3D = false
                        form.useUEFI = true
                    } else if form.selectedPreset.supportsAero3D && form.executionMode == .emulate {
                        form.useAero3D = (model.aeroRuntime != nil)
                    }
                }
            }

            TextField("VM Name", text: $form.name)

            if form.selectedPreset.supportsAero3D && form.architecture != .aarch64 && form.executionMode == .emulate {
                Toggle("Hardware 3D Acceleration (Aero Metal VMVGA)", isOn: $form.useAero3D)
                    .disabled(model.aeroRuntime == nil)
                if model.aeroRuntime == nil {
                    Text("Install aero-on-apple-silicon runtime to enable Metal 3D acceleration; Standard QEMU will be used.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("UEFI Firmware (EDK2 — Windows 10/11 & ARM64)", isOn: $form.useUEFI)
        }
    }

    private var storageSection: some View {
        Section("Storage") {
            Picker("Disk", selection: $form.diskMode) {
                ForEach(NewVMFormState.DiskMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if form.diskMode == .createNew {
                Stepper("Virtual Size: \(form.diskSizeGB) GB (thin qcow2)", value: $form.diskSizeGB, in: 1...512)
            } else {
                HStack {
                    TextField("Path to .qcow2 or .img", text: $form.existingDiskPath)
                    Button("Browse…") {
                        if let path = FilePicker.pickFile(title: "Choose Disk Image", extensions: ["qcow2", "img", "raw"]) {
                            form.existingDiskPath = path
                        }
                    }
                }
            }
        }
    }

    private var mediaSection: some View {
        Section("Installer / Driver Media (Optional)") {
            HStack {
                TextField("CD / DVD ISO Path", text: $form.selectedISOPath)
                if !model.discoveredISOs.isEmpty {
                    Menu("Quick Pick") {
                        ForEach(model.discoveredISOs) { iso in
                            Button(iso.name) { form.selectedISOPath = iso.path }
                        }
                    }
                }
                Button("Browse…") {
                    if let path = FilePicker.pickFile(title: "Choose ISO Image", extensions: ["iso"]) {
                        form.selectedISOPath = path
                    }
                }
            }
            Toggle("Boot from CD-ROM first", isOn: $form.bootFromCD)

            if form.selectedPreset.osFamily.isWin9xOrDOS || form.selectedPreset.osFamily == .windowsNT4 {
                HStack {
                    TextField("Floppy Image (.img / .flp)", text: $form.selectedFloppyPath)
                    Button("Browse…") {
                        if let path = FilePicker.pickFile(title: "Choose Floppy Image", extensions: ["img", "flp", "ima", "qcow2"]) {
                            form.selectedFloppyPath = path
                        }
                    }
                }
            }
        }
    }

    private func createVM() {
        form.isCreating = true
        let trimmedName = form.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso: String? = form.selectedISOPath.isEmpty ? nil : form.selectedISOPath
        let floppy: String? = form.selectedFloppyPath.isEmpty ? nil : form.selectedFloppyPath
        let preset = form.selectedPreset
        let arch = form.architecture
        let hvf = (form.executionMode == .virtualize)
        let aero = form.useAero3D && (model.aeroRuntime != nil)
        let uefi = form.useUEFI
        let mode = form.diskMode
        let size = form.diskSizeGB
        let existing = form.existingDiskPath
        let bootCD = form.bootFromCD
        let pickedIcon = form.customIconName

        Task {
            do {
                let diskPath: String
                if mode == .createNew {
                    diskPath = try model.store.createQcow2Disk(named: trimmedName, sizeGB: size, locator: model.locator)
                } else {
                    diskPath = existing
                }
                var cfg = preset.makeConfig(
                    name: trimmedName,
                    diskPath: diskPath,
                    isoPath: iso,
                    architecture: arch,
                    useHypervisor: hvf,
                    useAero3D: aero
                )
                cfg.useUEFI = uefi
                cfg.floppyPath = floppy
                cfg.bootFromCD = bootCD && iso != nil
                if let pickedIcon {
                    if pickedIcon.contains("/") {
                        cfg.iconName = (try? model.store.importCustomIcon(from: pickedIcon, for: cfg.id)) ?? pickedIcon
                    } else {
                        cfg.iconName = pickedIcon
                    }
                }
                await MainActor.run {
                    model.addVM(cfg)
                    form.isCreating = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    form.isCreating = false
                    model.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
