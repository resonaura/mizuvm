import AppKit
import SwiftUI

/// Multi-layer Apple-style optical progressive blur backdrop for VM hero screenshots.
/// Dynamically fills its container while anchoring the frosted progressive blur strictly
/// behind the top header band (~130 pt) so the rest of the screenshot stays 100% sharp.
struct ProgressiveBlurHero: View {
    let image: NSImage?
    var transitionKey: String = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let headerEnd = min(0.46, 138.0 / h)

            ZStack {
                if let image {
                    ZStack {
                        baseImage(image, width: w, height: h)

                        // Top progressive blur behind OS icon, title, and top-right controls
                        blurredLayer(image, width: w, height: h, radius: 6, topSolid: headerEnd * 0.48, topFadeEnd: headerEnd)
                        blurredLayer(image, width: w, height: h, radius: 14, topSolid: headerEnd * 0.28, topFadeEnd: headerEnd * 0.78)
                        blurredLayer(image, width: w, height: h, radius: 26, topSolid: headerEnd * 0.14, topFadeEnd: headerEnd * 0.56)

                        // Gentle top-only readability scrim (middle & bottom stay 100% crisp)
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.46), location: 0.0),
                                .init(color: .black.opacity(0.22), location: headerEnd * 0.48),
                                .init(color: .clear, location: headerEnd),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .frame(width: w, height: h)
                    .clipped()
                    .mizuBackgroundExtension()
                    .id(transitionKey)
                    .transition(.opacity)
                } else {
                    Color(nsColor: .quaternarySystemFill)
                        .frame(width: w, height: h)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : MizuMotion.smooth, value: transitionKey)
        }
    }

    private func baseImage(_ nsImage: NSImage, width: CGFloat, height: CGFloat) -> some View {
        Image(nsImage: nsImage)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: width, height: height)
            .clipped()
    }

    private func blurredLayer(
        _ nsImage: NSImage,
        width: CGFloat,
        height: CGFloat,
        radius: CGFloat,
        topSolid: CGFloat,
        topFadeEnd: CGFloat
    ) -> some View {
        baseImage(nsImage, width: width, height: height)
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
