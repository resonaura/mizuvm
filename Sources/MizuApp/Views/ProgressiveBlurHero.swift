import AppKit
import SwiftUI

/// Multi-layer Apple-style optical progressive blur backdrop for VM hero screenshots.
/// Smoothly feathers from deep frosted blur behind the top header bar down to a
/// 100% sharp screenshot across the middle and bottom.
struct ProgressiveBlurHero: View {
    let image: NSImage?
    let height: CGFloat

    var body: some View {
        if let image {
            ZStack {
                baseImage(image)

                // Top progressive blur behind OS icon, title, and top-right controls
                blurredLayer(image, radius: 6, topSolid: 0.22, topFadeEnd: 0.48)
                blurredLayer(image, radius: 14, topSolid: 0.13, topFadeEnd: 0.36)
                blurredLayer(image, radius: 26, topSolid: 0.06, topFadeEnd: 0.25)

                // Gentle top-only readability scrim (bottom stays 100% crisp)
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.46), location: 0.0),
                        .init(color: .black.opacity(0.22), location: 0.22),
                        .init(color: .clear, location: 0.46),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(height: height)
            .clipped()
            .mizuBackgroundExtension()
        } else {
            MizuTheme.heroGradient
                .frame(height: height)
                .mizuBackgroundExtension()
        }
    }

    private func baseImage(_ nsImage: NSImage) -> some View {
        Image(nsImage: nsImage)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(height: height)
            .clipped()
    }

    private func blurredLayer(_ nsImage: NSImage, radius: CGFloat, topSolid: CGFloat, topFadeEnd: CGFloat) -> some View {
        baseImage(nsImage)
            .blur(radius: radius, opaque: true)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .white, location: 0.0),
                        .init(color: .white, location: topSolid),
                        .init(color: .clear, location: topFadeEnd),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
    }
}
