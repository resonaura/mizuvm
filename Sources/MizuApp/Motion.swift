import MizuCore
import SwiftUI

/// Subtle, Apple HIG-aligned motion curves used consistently across MizuVM.
enum MizuMotion {
    /// Crisp micro-interactions (hover controls, selection rings, status dots).
    static var quick: Animation {
        if #available(macOS 14.0, *) {
            return .snappy(duration: 0.20, extraBounce: 0.0)
        }
        return .spring(response: 0.22, dampingFraction: 0.90)
    }
    /// Calm cross-fades (VM switching, Overview/Console toggle, Settings sections).
    static let smooth = Animation.easeInOut(duration: 0.20)
    /// Gentle layout transitions (hero action dock, banners, list reordering).
    static let layout = Animation.spring(response: 0.28, dampingFraction: 0.88)
}

/// Adaptive semantic status dot that gently breathes while a VM is starting or stopping
/// and stays completely static when Reduce Motion is enabled.
struct StatusPulseDot: View {
    let status: VMRunStatus
    var size: CGFloat = 8
    var strokeBackground: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var pulsing = StateBox<Bool>(false)

    private var isTransitional: Bool {
        status == .starting || status == .stopping
    }

    var body: some View {
        Circle()
            .fill(MizuTheme.statusColor(for: status))
            .frame(width: size, height: size)
            .overlay {
                if strokeBackground {
                    Circle().strokeBorder(.background, lineWidth: 1.5)
                }
            }
            .opacity(isTransitional && !reduceMotion && pulsing.value ? 0.35 : 1.0)
            .onAppear {
                updatePulse()
            }
            .mizuOnChange(of: status) { _ in
                updatePulse()
            }
    }

    private func updatePulse() {
        guard isTransitional && !reduceMotion else {
            pulsing.value = false
            return
        }
        pulsing.value = false
        withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
            pulsing.value = true
        }
    }
}
