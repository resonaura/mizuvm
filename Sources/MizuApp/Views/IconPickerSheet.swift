import AppKit
import Combine
import MizuCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class IconPickerState: ObservableObject {
    @Published var query: String = ""
    @Published var selectedIcon: String?
    @Published var isDropTargeted: Bool = false

    init(initialIcon: String?) {
        self.selectedIcon = initialIcon
    }
}

struct IconPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: String
    let fallbackSymbol: String
    let defaultIconName: String
    let onCommit: (String?) -> Void

    @StateObject private var ui: IconPickerState

    init(
        title: String,
        fallbackSymbol: String,
        defaultIconName: String,
        currentIcon: String?,
        onCommit: @escaping (String?) -> Void
    ) {
        self.title = title
        self.fallbackSymbol = fallbackSymbol
        self.defaultIconName = defaultIconName
        self.onCommit = onCommit
        _ui = StateObject(wrappedValue: IconPickerState(initialIcon: currentIcon))
    }

    private var effectivePreviewIcon: String {
        if let sel = ui.selectedIcon, !sel.isEmpty {
            return sel
        }
        return defaultIconName
    }

    private var filteredIcons: [String] {
        let all = OSIconStore.shared.availableIconNames
        let q = ui.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            let featured = OSIconStore.featuredIconNames.filter { all.contains($0) }
            let featuredSet = Set(featured)
            let rest = all.filter { !featuredSet.contains($0) }
            return featured + rest
        }
        return all.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            previewAndActions
            Divider()
            iconGrid
        }
        .frame(width: 580, height: 500)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    onCommit(ui.selectedIcon)
                    dismiss()
                }
            }
        }
    }

    private var previewAndActions: some View {
        HStack(spacing: 16) {
            OSIconView(
                iconName: effectivePreviewIcon,
                fallbackSymbol: fallbackSymbol,
                size: 56,
                showGlassBackdrop: false
            )
            .padding(6)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        ui.isDropTargeted ? Color.accentColor : Color.clear,
                        style: StrokeStyle(lineWidth: 2, dash: [4, 3])
                    )
            )
            .onDrop(of: [.fileURL], isTargeted: $ui.isDropTargeted) { providers in
                handleImageDrop(providers)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)

                Text(iconSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Button {
                        if let path = FilePicker.pickFile(
                            title: "Choose Custom Icon Image",
                            extensions: OSIconStore.supportedCustomExtensions
                        ) {
                            ui.selectedIcon = path
                        }
                    } label: {
                        Label("Choose Custom Image…", systemImage: "photo")
                    }
                    .controlSize(.small)

                    Button("Use Default") {
                        ui.selectedIcon = nil
                    }
                    .controlSize(.small)
                    .disabled(ui.selectedIcon == nil)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private var iconSubtitle: String {
        guard let sel = ui.selectedIcon, !sel.isEmpty else {
            return "Default OS icon (\(defaultIconName)) — or drop an image onto the icon"
        }
        if sel.contains("/") {
            return "Custom image: \(URL(fileURLWithPath: sel).lastPathComponent)"
        }
        return "Bundled icon: \(sel)"
    }

    private var iconGrid: some View {
        VStack(spacing: 10) {
            MizuSearchField(
                prompt: "Search \(OSIconStore.shared.availableIconNames.count) OS icons…",
                text: $ui.query
            )
            .padding(.horizontal, 16)
            .padding(.top, 12)

            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7),
                    spacing: 10
                ) {
                    ForEach(filteredIcons, id: \.self) { name in
                        let isSelected = effectivePreviewIcon.caseInsensitiveCompare(name) == .orderedSame
                        Button {
                            ui.selectedIcon = name
                        } label: {
                            VStack(spacing: 4) {
                                OSIconView(
                                    iconName: name,
                                    fallbackSymbol: fallbackSymbol,
                                    size: 40,
                                    showGlassBackdrop: false
                                )
                                Text(name)
                                    .font(.caption2)
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(name)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .animation(reduceMotion ? nil : MizuMotion.quick, value: ui.query)
                .animation(reduceMotion ? nil : MizuMotion.quick, value: ui.selectedIcon)
            }
        }
    }

    private func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let url else { return }
            let ext = url.pathExtension.lowercased()
            guard OSIconStore.supportedCustomExtensions.contains(ext) else { return }
            let path = url.path
            Task { @MainActor in
                ui.selectedIcon = path
            }
        }
        return true
    }
}
