import Combine
import MizuCore
import SwiftUI

@MainActor
private final class NewVMFormState: ObservableObject {
    @Published var selectedPresetId: String = "vista-aero"
    @Published var name: String = "Windows Vista"
    @Published var customIconName: String?
    @Published var showingIconPicker: Bool = false
    @Published var diskMode: DiskMode = .createNew
    @Published var diskSizeGB: Int = 24
    @Published var existingDiskPath: String = ""
    @Published var selectedISOPath: String = ""
    @Published var bootFromCD: Bool = true
    @Published var isCreating: Bool = false

    enum DiskMode: String, CaseIterable, Identifiable {
        case createNew = "Create New qcow2 Disk"
        case useExisting = "Use Existing Disk Image"
        var id: String { rawValue }
    }

    var selectedPreset: VMPreset {
        VMPreset.all.first { $0.id == selectedPresetId } ?? VMPreset.all[0]
    }
}

struct NewVMSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @StateObject private var form = NewVMFormState()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("New Virtual Machine")
                    .font(.title3.bold())
                Spacer()
                Button("Cancel") { dismiss() }
                    .mizuGlassButton()
                    .keyboardShortcut(.cancelAction)
                Button(form.isCreating ? "Creating…" : "Create VM") {
                    createVM()
                }
                .mizuGlassButton()
                .disabled(form.isCreating || form.name.trimmingCharacters(in: .whitespaces).isEmpty || (form.diskMode == .useExisting && form.existingDiskPath.isEmpty))
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider()

            Form {
                Section("Preset") {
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
                                ForEach(VMPreset.all) { preset in
                                    Text(preset.title).tag(preset.id)
                                }
                            }
                            .onChange(of: form.selectedPresetId) { _, _ in
                                form.name = form.selectedPreset.title
                                form.diskSizeGB = form.selectedPreset.defaultDiskGB
                            }
                            Text(form.selectedPreset.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    TextField("VM Name", text: $form.name)
                }

                Section("Storage") {
                    Picker("Disk", selection: $form.diskMode) {
                        ForEach(NewVMFormState.DiskMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if form.diskMode == .createNew {
                        Stepper("Virtual Size: \(form.diskSizeGB) GB (thin qcow2)", value: $form.diskSizeGB, in: 1...256)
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

                Section("Boot / Driver ISO (Optional)") {
                    HStack {
                        TextField("ISO Image Path", text: $form.selectedISOPath)
                        Menu("Quick Pick") {
                            ForEach(model.discoveredISOs) { iso in
                                Button(iso.name) { form.selectedISOPath = iso.path }
                            }
                        }
                        Button("Browse…") {
                            if let path = FilePicker.pickFile(title: "Choose ISO Image", extensions: ["iso"]) {
                                form.selectedISOPath = path
                            }
                        }
                    }
                    Toggle("Boot from CD-ROM first", isOn: $form.bootFromCD)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 580, height: 470)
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

    private func createVM() {
        form.isCreating = true
        let trimmedName = form.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso: String? = form.selectedISOPath.isEmpty ? nil : form.selectedISOPath
        let preset = form.selectedPreset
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
                var cfg = preset.makeConfig(trimmedName, diskPath, iso)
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
