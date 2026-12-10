import AppKit
import MizuCore
import SwiftUI

/// Step-by-step guest driver instructions with one-click driver CD insertion.
struct DriverGuideSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let vmId: UUID

    private var vm: VMConfig? {
        model.vms.first { $0.id == vmId }
    }

    var body: some View {
        Group {
            if let vm {
                content(for: vm)
            } else {
                Text("Virtual machine not found.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 560, height: 520)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func content(for vm: VMConfig) -> some View {
        let driverISO = model.store.recommendedDriverISO(for: vm.osFamily)
        let isInserted = driverISO != nil && vm.cdromISOPath == driverISO

        Form {
            Section {
                MizuLabeledContent("Driver CD") {
                    HStack(spacing: 8) {
                        if isInserted {
                            Label("Inserted as drive D:", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        if let driverISO {
                            Button(isInserted ? "Eject" : "Insert Driver CD") {
                                model.changeCD(vmId: vm.id, isoPath: isInserted ? nil : driverISO)
                            }
                        } else {
                            Text("Not available for this OS")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Guest Drivers — \(vm.name)")
            } footer: {
                if let guide = DriverGuide.make(for: vm) {
                    Text(guide.headline)
                }
            }

            if let guide = DriverGuide.make(for: vm) {
                Section("Inside the Guest") {
                    ForEach(Array(guide.steps.enumerated()), id: \.element.id) { index, step in
                        stepRow(number: index + 1, step: step)
                    }
                }

                if let note = guide.note {
                    Section("Troubleshooting") {
                        Text(note)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Section {
                    Text("No bundled drivers are needed for this guest.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .mizuGroupedForm()
    }

    private func stepRow(number: Int, step: DriverGuideStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "\(number).circle.fill")
                .foregroundStyle(.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.body.weight(.semibold))
                Text(step.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let path = step.cdPath {
                    HStack(spacing: 6) {
                        Text(path)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(path, forType: .string)
                            model.showToast("Copied \(path)")
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy path")
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
