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
    @Published var executionMode: VMExecutionMode = VMArchitecture.hostArchitecture == .x86_64 ? .virtualize : .emulate
    @Published var selectedPresetId: String = VMArchitecture.hostArchitecture == .x86_64 ? "win7-aero" : "vista-aero"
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
        case createNew = "Create New Disk"
        case useExisting = "Use Existing Image"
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
            ? "Apple Silicon (ARM64, Apple Hypervisor)"
            : "Intel Mac (x64, Apple Hypervisor)"
    }

    private var executionModeDescription: String {
        switch form.executionMode {
        case .virtualize:
            return VMArchitecture.hostArchitecture == .aarch64
                ? "Native Apple Hypervisor speed for ARM64 operating systems (Windows 10/11 ARM, Linux)."
                : "Native Apple Hypervisor speed for x86 and x64 operating systems (Windows NT–11, Linux)."
        case .emulate:
            return "QEMU TCG with optional Aero 3D Metal acceleration for any CPU architecture (Windows 3.11–11, Linux)."
        }
    }

    var body: some View {
        Form {
            executionModeSection
            presetSection
            storageSection
            mediaSection
        }
        .mizuGroupedForm()
        .frame(width: 580, height: 560)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(form.isCreating ? "Creating…" : "Create VM") {
                    createVM()
                }
                .disabled(
                    form.isCreating
                        || form.name.trimmingCharacters(in: .whitespaces).isEmpty
                        || (form.diskMode == .useExisting && form.existingDiskPath.isEmpty)
                )
            }
        }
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

    private var executionModeSection: some View {
        Section {
            Picker("Mode", selection: $form.executionMode) {
                ForEach(VMExecutionMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .mizuOnChange(of: form.executionMode) { _ in
                if !form.filteredPresets.contains(where: { $0.id == form.selectedPresetId }),
                   let first = form.filteredPresets.first {
                    form.selectedPresetId = first.id
                }
                form.applyPresetDefaults(
                    aeroAvailable: model.aeroRuntime != nil,
                    recommendedDriverISO: model.store.recommendedDriverISO(for: form.selectedPreset.osFamily)
                )
            }

            MizuLabeledValue("Host", value: hostSummary)
        } header: {
            Text("Execution Mode")
        } footer: {
            Text(executionModeDescription)
        }
    }

    private var presetSection: some View {
        Section {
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

            MizuLabeledContent("Icon") {
                HStack(spacing: 10) {
                    OSIconView(
                        iconName: form.customIconName ?? form.selectedPreset.osFamily.defaultIconName,
                        fallbackSymbol: form.selectedPreset.osFamily.sfSymbol,
                        size: 26,
                        showGlassBackdrop: false
                    )
                    Button("Choose…") {
                        form.showingIconPicker = true
                    }
                }
            }

            if form.selectedPreset.supportsAero3D && form.architecture != .aarch64 && form.executionMode == .emulate {
                Toggle("Hardware 3D Acceleration (Aero Metal VMVGA)", isOn: $form.useAero3D)
                    .disabled(model.aeroRuntime == nil)
            }

            Toggle("UEFI Firmware (EDK2)", isOn: $form.useUEFI)
        } header: {
            Text("Operating System & Architecture")
        } footer: {
            Text(form.selectedPreset.subtitle)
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
                    TextField("Disk Image Path", text: $form.existingDiskPath, prompt: Text("/path/to/disk.qcow2"))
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
                TextField("CD / DVD ISO", text: $form.selectedISOPath, prompt: Text("Optional .iso image"))
                if !model.discoveredISOs.isEmpty {
                    Menu("Quick Pick") {
                        ForEach(model.discoveredISOs) { iso in
                            Button(iso.name) { form.selectedISOPath = iso.path }
                        }
                    }
                    .fixedSize()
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
                    TextField("Floppy Image", text: $form.selectedFloppyPath, prompt: Text("Optional .img / .flp"))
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
