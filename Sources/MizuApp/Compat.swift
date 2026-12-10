import AppKit
import MizuCore
import SwiftUI

/// Adaptive macOS 12–27 semantic system colors without any custom RGB fills.
enum MizuColors {
    static var quaternaryFill: Color {
        if #available(macOS 14.0, *) {
            return Color(nsColor: .quaternarySystemFill)
        }
        return Color.primary.opacity(0.04)
    }

    static var tertiaryFill: Color {
        if #available(macOS 14.0, *) {
            return Color(nsColor: .tertiarySystemFill)
        }
        return Color.primary.opacity(0.06)
    }
}

extension View {
    /// Cross-version `onChange` supporting macOS 12–27 with zero deprecation warnings on macOS 14+.
    @ViewBuilder
    func mizuOnChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }

    /// Applies `.formStyle(.grouped)` on macOS 13+ and clean inset padding on macOS 12 Monterey.
    @ViewBuilder
    func mizuGroupedForm() -> some View {
        if #available(macOS 13.0, *) {
            self.formStyle(.grouped)
        } else {
            ScrollView {
                self.padding(16)
            }
        }
    }

    @ViewBuilder
    func mizuNumericContentTransition() -> some View {
        if #available(macOS 13.0, *) {
            self.contentTransition(.numericText())
        } else {
            self
        }
    }
}

/// Manages native AppKit display windows for running VMs across macOS 12 Monterey through macOS 27+.
/// Re-uses and raises an existing window for the same VM instead of opening duplicate windows.
@MainActor
final class DisplayWindowManager {
    static let shared = DisplayWindowManager()

    private var windows: [UUID: NSWindow] = [:]
    private var closeObservers: [UUID: NSObjectProtocol] = [:]

    func open(vmId: UUID, model: AppModel) {
        if let existing = windows[vmId] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = VMDisplayWindow(vmId: vmId)
            .environmentObject(model)
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(contentViewController: hosting)
        win.setContentSize(NSSize(width: 1024, height: 768))
        win.minSize = NSSize(width: 480, height: 360)
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.toolbarStyle = .unified
        win.titleVisibility = .visible
        win.title = model.vms.first(where: { $0.id == vmId })?.name ?? "MizuVM Display"
        win.isReleasedWhenClosed = false
        win.center()

        windows[vmId] = win
        closeObservers[vmId] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: win,
            queue: .main
        ) { [weak self, weak model] _ in
            Task { @MainActor [weak self, weak model] in
                guard let self else { return }
                model?.captureScreenshot(vmId, silent: true)
                self.windows.removeValue(forKey: vmId)
                if let obs = self.closeObservers.removeValue(forKey: vmId) {
                    NotificationCenter.default.removeObserver(obs)
                }
            }
        }

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close(vmId: UUID) {
        windows[vmId]?.close()
    }

    func closeAll() {
        for (_, win) in windows {
            win.close()
        }
        windows.removeAll()
    }
}
