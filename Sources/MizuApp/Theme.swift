import AppKit
import Combine
import MizuCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class StateBox<Value>: ObservableObject {
    @Published var value: Value
    init(_ initialValue: Value) {
        self.value = initialValue
    }
}

enum MizuTheme {
    static let waterAccent = Color(red: 0.14, green: 0.62, blue: 0.94)
    static let aeroCyan = Color(red: 0.18, green: 0.78, blue: 0.88)
    static let deepWater = Color(red: 0.08, green: 0.25, blue: 0.44)

    static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.07, green: 0.17, blue: 0.30),
            Color(red: 0.09, green: 0.31, blue: 0.46),
            Color(red: 0.12, green: 0.45, blue: 0.56),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func accentColor(for family: VMOSFamily, backend: VMBackend) -> Color {
        if backend == .aero3d {
            return aeroCyan
        }
        switch family {
        case .windowsVista, .windows7: return waterAccent
        case .windowsXP: return Color(red: 0.22, green: 0.56, blue: 0.92)
        case .windows2000: return Color(red: 0.32, green: 0.50, blue: 0.78)
        case .windowsME, .windows98, .windows95: return Color(red: 0.09, green: 0.58, blue: 0.58)
        case .linux: return Color.orange
        case .other: return Color.secondary
        }
    }

    static func statusColor(for status: VMRunStatus) -> Color {
        switch status {
        case .stopped: return .secondary.opacity(0.5)
        case .starting, .stopping: return .orange
        case .running: return .green
        case .error: return .red
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func formatMB(_ mb: Int) -> String {
        if mb >= 1024 && mb % 1024 == 0 {
            return "\(mb / 1024) GB"
        } else if mb >= 1024 {
            return String(format: "%.1f GB", Double(mb) / 1024.0)
        }
        return "\(mb) MB"
    }
}

@MainActor
enum FilePicker {
    static func pickFile(title: String, extensions: [String], allowDirectories: Bool = false) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowDirectories
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if !extensions.isEmpty {
            panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
