import SwiftUI

enum MizuGlassVariant {
    case regular
    case clear
}

/// Only `.danger` and `.warning` carry semantic Apple tints; all normal controls stay neutral.
enum MizuButtonTone {
    case neutral
    case danger
    case warning
}

struct MizuGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

extension View {
    @ViewBuilder
    func mizuGlass<S: InsettableShape>(
        _ variant: MizuGlassVariant = .regular,
        tint: Color? = nil,
        interactive: Bool = false,
        in shape: S
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = (variant == .clear ? .clear : .regular)
            let tinted: Glass = tint != nil ? base.tint(tint) : base
            let styled: Glass = interactive ? tinted.interactive() : tinted
            self.glassEffect(styled, in: shape)
        } else {
            self.mizuMaterialFallback(variant, tint: tint, in: shape)
        }
        #else
        self.mizuMaterialFallback(variant, tint: tint, in: shape)
        #endif
    }

    /// Pre-Liquid-Glass fallback: system material, or a solid system tint when one is requested.
    @ViewBuilder
    private func mizuMaterialFallback<S: InsettableShape>(_ variant: MizuGlassVariant, tint: Color?, in shape: S) -> some View {
        if let tint {
            self
                .background(shape.fill(tint))
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75))
        } else {
            self
                .background(variant == .clear ? .ultraThinMaterial : .regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    func mizuGlassCapsule(
        _ variant: MizuGlassVariant = .regular,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        self.mizuGlass(variant, tint: tint, interactive: interactive, in: Capsule())
    }

    @ViewBuilder
    func mizuGlassCircle(
        _ variant: MizuGlassVariant = .regular,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        self.mizuGlass(variant, tint: tint, interactive: interactive, in: Circle())
    }

    @ViewBuilder
    func mizuGlassRoundedRect(
        cornerRadius: CGFloat = 14,
        variant: MizuGlassVariant = .regular,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        self.mizuGlass(
            variant,
            tint: tint,
            interactive: interactive,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }

    /// Native Apple Liquid Glass button.
    /// Neutral buttons remain colorless glass; only `.danger` (systemRed) and `.warning` (systemOrange) are tinted.
    @ViewBuilder
    func mizuGlassButton(tone: MizuButtonTone = .neutral) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            switch tone {
            case .neutral:
                self.buttonStyle(.glass)
            case .danger:
                self.buttonStyle(.glassProminent).tint(MizuTheme.danger)
            case .warning:
                self.buttonStyle(.glassProminent).tint(MizuTheme.warning)
            }
        } else {
            switch tone {
            case .neutral:
                self.buttonStyle(.bordered)
            case .danger:
                self.buttonStyle(.borderedProminent).tint(MizuTheme.danger)
            case .warning:
                self.buttonStyle(.borderedProminent).tint(MizuTheme.warning)
            }
        }
        #else
        switch tone {
        case .neutral:
            self.buttonStyle(.bordered)
        case .danger:
            self.buttonStyle(.borderedProminent).tint(MizuTheme.danger)
        case .warning:
            self.buttonStyle(.borderedProminent).tint(MizuTheme.warning)
        }
        #endif
    }

    @ViewBuilder
    func mizuBackgroundExtension() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
        #else
        self
        #endif
    }
}
