import AppKit
import SwiftUI

/// Multi-layer Apple-style optical progressive blur backdrop for VM hero screenshots.
/// Smoothly feathers from deep frosted blur behind the top OS header (and gently beneath
/// the bottom controls dock) to a 100% sharp screenshot across the center.
struct ProgressiveBlurHero: View {
    let image: NSImage?
    let height: CGFloat

    var body: some View {
        if let image {
            ZStack {
                baseImage(image)

                // Top progressive blur behind OS icon, title, and subtitle (3 overlapping radii)
                blurredLayer(image, radius: 6, topSolid: 0.24, topFadeEnd: 0.50)
                blurredLayer(image, radius: 14, topSolid: 0.14, topFadeEnd: 0.38)
                blurredLayer(image, radius: 26, topSolid: 0.06, topFadeEnd: 0.26)

                // Bottom soft progressive blur under the floating glass action dock
                blurredBottomLayer(image, radius: 10, bottomFadeStart: 0.58, bottomSolid: 0.86)
                blurredBottomLayer(image, radius: 22, bottomFadeStart: 0.70, bottomSolid: 0.94)

                // Gentle neutral readability scrims (no hard edges)
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.46), location: 0.0),
                        .init(color: .black.opacity(0.24), location: 0.22),
                        .init(color: .clear, location: 0.48),
                        .init(color: .clear, location: 0.62),
                        .init(color: .black.opacity(0.42), location: 1.0),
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

    private func blurredBottomLayer(_ nsImage: NSImage, radius: CGFloat, bottomFadeStart: CGFloat, bottomSolid: CGFloat) -> some View {
        baseImage(nsImage)
            .blur(radius: radius, opaque: true)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: bottomFadeStart),
                        .init(color: .white, location: bottomSolid),
                        .init(color: .white, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
    }
}
