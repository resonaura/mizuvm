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

    /// Computes an aspect-locked window frame expanded to fill the visible screen height
    /// (preserving guest aspect ratio and clamping width if an ultrawide guest exceeds screen width).
    public static func heightFillWindowFrame(
        currentFrame: CGRect,
        visibleFrame: CGRect,
        chromeSize: CGSize,
        guestSize: CGSize,
        lockAspectRatio: Bool,
        stretchFill: Bool
    ) -> CGRect {
        let targetFrameH = max(320 + chromeSize.height, floor(visibleFrame.height))
        let targetCanvasH = max(320, targetFrameH - chromeSize.height)

        let frameW: CGFloat
        let frameH: CGFloat

        if lockAspectRatio && !stretchFill && guestSize.width > 0 && guestSize.height > 0 {
            let aspect = max(0.25, guestSize.width / guestSize.height)
            var canvasW = round(targetCanvasH * aspect)
            var canvasH = targetCanvasH
            let maxCanvasW = max(480, floor(visibleFrame.width - chromeSize.width))
            if canvasW > maxCanvasW {
                canvasW = maxCanvasW
                canvasH = max(320, round(canvasW / aspect))
            }
            frameW = canvasW + chromeSize.width
            frameH = canvasH + chromeSize.height
        } else {
            frameW = min(visibleFrame.width, max(480 + chromeSize.width, currentFrame.width))
            frameH = targetFrameH
        }

        var originX = round(currentFrame.midX - frameW * 0.5)
        if originX + frameW > visibleFrame.maxX {
            originX = max(visibleFrame.minX, visibleFrame.maxX - frameW)
        }
        if originX < visibleFrame.minX {
            originX = visibleFrame.minX
        }

        var originY = round(visibleFrame.maxY - frameH)
        if originY < visibleFrame.minY {
            originY = visibleFrame.minY
        }

        return CGRect(x: originX, y: originY, width: round(frameW), height: round(frameH))
    }

    /// Computes a restored window frame after exiting height-fill mode, clamping safely within `visibleFrame`
    /// and adapting aspect ratio only if the guest resolution aspect changed while height-filled.
    public static func restoredWindowFrame(
        savedFrame: CGRect,
        visibleFrame: CGRect,
        chromeSize: CGSize,
        guestSize: CGSize,
        lockAspectRatio: Bool,
        stretchFill: Bool,
        savedAspect: Double?
    ) -> CGRect {
        var target = savedFrame
        if lockAspectRatio, !stretchFill, guestSize.width > 0, guestSize.height > 0 {
            let currentAspect = Double(guestSize.width) / Double(guestSize.height)
            let aspectChanged = savedAspect.map { abs(currentAspect - $0) > 0.015 } ?? false
            if aspectChanged {
                let ratio = CGFloat(max(0.25, currentAspect))
                let savedCanvasW = max(480, savedFrame.width - chromeSize.width)
                let newCanvasH = max(320, round(savedCanvasW / ratio))
                let newH = min(visibleFrame.height, newCanvasH + chromeSize.height)
                let adjustedCanvasH = max(320, newH - chromeSize.height)
                let newW = min(visibleFrame.width, max(480 + chromeSize.width, round(adjustedCanvasH * ratio) + chromeSize.width))
                target = CGRect(
                    x: savedFrame.origin.x,
                    y: savedFrame.maxY - newH,
                    width: newW,
                    height: newH
                )
            }
        }

        target.size.width = min(target.width, visibleFrame.width)
        target.size.height = min(target.height, visibleFrame.height)
        if target.maxX > visibleFrame.maxX {
            target.origin.x = max(visibleFrame.minX, visibleFrame.maxX - target.width)
        }
        if target.minX < visibleFrame.minX {
            target.origin.x = visibleFrame.minX
        }
        if target.minY < visibleFrame.minY {
            target.origin.y = visibleFrame.minY
        }
        if target.maxY > visibleFrame.maxY {
            target.origin.y = max(visibleFrame.minY, visibleFrame.maxY - target.height)
        }
        return CGRect(
            x: round(target.origin.x),
            y: round(target.origin.y),
            width: round(target.width),
            height: round(target.height)
        )
    }
}
