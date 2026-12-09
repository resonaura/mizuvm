import SwiftUI

enum MizuGlassVariant {
    case regular
    case clear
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
            self
                .background(variant == .clear ? .ultraThinMaterial : .regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
        }
        #else
        self
            .background(variant == .clear ? .ultraThinMaterial : .regularMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
        #endif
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

    @ViewBuilder
    func mizuGlassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                if let tint {
                    self.buttonStyle(.glassProminent).tint(tint)
                } else {
                    self.buttonStyle(.glassProminent)
                }
            } else {
                if let tint {
                    self.buttonStyle(.glass).tint(tint)
                } else {
                    self.buttonStyle(.glass)
                }
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent).tint(tint ?? MizuTheme.waterAccent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
        #else
        if prominent {
            self.buttonStyle(.borderedProminent).tint(tint ?? MizuTheme.waterAccent)
        } else {
            self.buttonStyle(.bordered)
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
