import CoreGraphics
import Foundation

/// Pure pixel-scaling geometry shared by `VMDisplaySession`, `VMCanvasNSView`,
/// `DisplayWindowAspectController`, and `MizuSelfTest`.
public enum RetinaDisplayMath {
    /// Converts a host window canvas size in macOS `points` into an even guest pixel resolution.
    public static func scaledGuestSize(
        canvasWidth: Int,
        canvasHeight: Int,
        retinaMode: Bool,
        backingScale: CGFloat
    ) -> (width: Int, height: Int) {
        let factor = retinaMode ? max(1.0, Double(backingScale)) : 1.0
        let rawW = Int(round(Double(canvasWidth) * factor))
        let rawH = Int(round(Double(canvasHeight) * factor))
        let evenW = max(640, min(4096, (rawW / 2) * 2))
        let evenH = max(480, min(2560, (rawH / 2) * 2))
        return (evenW, evenH)
    }

    /// Converts a guest pixel size into its 1:1 logical size in macOS `points`.
    public static func nativePointSize(
        guestWidth: Int,
        guestHeight: Int,
        retinaMode: Bool,
        backingScale: CGFloat
    ) -> CGSize {
        let denom = retinaMode ? max(1.0, backingScale) : 1.0
        return CGSize(
            width: max(1, floor(CGFloat(guestWidth) / denom)),
            height: max(1, floor(CGFloat(guestHeight) / denom))
        )
    }
}
