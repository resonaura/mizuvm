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

    /// Apple's adaptive neutral selection fill (no system accent color).
    static var neutralSelection: Color {
        Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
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

    /// Native list context menu + double-click primary action (macOS 13+).
    /// macOS 12 rows attach their own `.contextMenu` and double-tap gesture instead.
    @ViewBuilder
    func mizuSidebarPrimaryAction<M: View>(
        @ViewBuilder menu: @escaping (UUID) -> M,
        primaryAction: @escaping (UUID) -> Void
    ) -> some View {
        if #available(macOS 13.0, *) {
            self.contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first {
                    menu(id)
                }
            } primaryAction: { ids in
                if let id = ids.first {
                    primaryAction(id)
                }
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func mizuNeutralSidebarSelection() -> some View {
        self.background(SidebarSelectionNeutralizer())
    }

    @ViewBuilder
    func mizuNeutralListRowSelection(_ isSelected: Bool) -> some View {
        self.listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? MizuColors.neutralSelection : .clear)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        )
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

/// Native `LabeledContent` on macOS 13+ with clean aligned fallback on macOS 12 Monterey.
struct MizuLabeledContent<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        if #available(macOS 13.0, *) {
            LabeledContent(title) {
                content()
            }
        } else {
            HStack {
                Text(title)
                Spacer()
                content()
            }
        }
    }
}

/// Native `LabeledContent(title, value:)` on macOS 13+ with aligned fallback on macOS 12 Monterey.
struct MizuLabeledValue: View {
    let title: String
    let value: String

    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        if #available(macOS 13.0, *) {
            LabeledContent(title, value: value)
        } else {
            HStack {
                Text(title)
                Spacer()
                Text(value)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Sets the hosting `NSWindow` subtitle (native title-bar secondary text) from SwiftUI.
struct WindowSubtitleSetter: NSViewRepresentable {
    let subtitle: String

    func makeNSView(context: Context) -> SubtitleObserverView {
        let view = SubtitleObserverView(frame: .zero)
        view.subtitle = subtitle
        return view
    }

    func updateNSView(_ nsView: SubtitleObserverView, context: Context) {
        nsView.subtitle = subtitle
        nsView.applySubtitle()
    }

    final class SubtitleObserverView: NSView {
        var subtitle: String = ""

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applySubtitle()
        }

        func applySubtitle() {
            let value = subtitle
            if let win = window {
                if win.subtitle != value {
                    win.subtitle = value
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let win = self.window, win.subtitle != self.subtitle else { return }
                win.subtitle = self.subtitle
            }
        }
    }
}

/// Native AppKit `NSSearchField` for sheets across macOS 12–27 (authentic system search chrome).
struct MizuSearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        return field
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        if nsView.placeholderString != prompt {
            nsView.placeholderString = prompt
        }
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            let next = field.stringValue
            if text.wrappedValue != next {
                text.wrappedValue = next
            }
        }
    }
}

/// Disables `NSTableView`'s system-accent selection highlight pill inside SwiftUI `List(.sidebar)`
/// so selected rows render with `.mizuNeutralListRowSelection` instead of loud accent colors.
private struct SidebarSelectionNeutralizer: NSViewRepresentable {
    func makeNSView(context: Context) -> ObserverView {
        ObserverView(frame: .zero)
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.neutralizeTable()
    }

    final class ObserverView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            neutralizeTable()
        }

        func neutralizeTable() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                var cur: NSView? = self.enclosingScrollView ?? self.superview
                for _ in 0..<4 {
                    guard let node = cur else { break }
                    if let table = Self.findTableView(in: node) {
                        if table.selectionHighlightStyle != .none {
                            table.selectionHighlightStyle = .none
                        }
                        return
                    }
                    cur = node.superview
                }
            }
        }

        private static func findTableView(in root: NSView) -> NSTableView? {
            if let tv = root as? NSTableView {
                return tv
            }
            for child in root.subviews {
                if let found = findTableView(in: child) {
                    return found
                }
            }
            return nil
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
