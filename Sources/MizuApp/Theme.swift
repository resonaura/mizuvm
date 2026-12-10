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
    // Pure Apple macOS semantic colors — no custom chromatic button tints
    static let danger = Color(nsColor: .systemRed)
    static let warning = Color(nsColor: .systemOrange)
    static let success = Color(nsColor: .systemGreen)

    static let heroGradient = LinearGradient(
        colors: [
            Color(white: 0.14),
            Color(white: 0.09),
            Color(white: 0.06),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func statusColor(for status: VMRunStatus) -> Color {
        switch status {
        case .stopped: return .secondary.opacity(0.5)
        case .starting, .stopping: return warning
        case .running: return success
        case .error: return danger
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
