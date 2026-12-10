import CoreGraphics
import Foundation
import XCTest
@testable import MizuCore

final class ScreenshotCodecTests: XCTestCase {
    private func makeSolidImage(r: UInt8, g: UInt8, b: UInt8) throws -> CGImage {
        let w = 32
        let h = 32
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = 255
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
    }

    func testDetectsBlankFramesAndSavesAtomicPNG() throws {
        let black = try makeSolidImage(r: 0, g: 0, b: 0)
        XCTAssertTrue(ScreenshotCodec.isMostlyBlank(black))

        let teal = try makeSolidImage(r: 0, g: 128, b: 128)
        XCTAssertFalse(ScreenshotCodec.isMostlyBlank(teal))

        let path = "/tmp/mizuvm-shot-test-\(UUID().uuidString).png"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try ScreenshotCodec.savePNG(teal, to: path)
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertGreaterThan(data.count, 32)
        // PNG magic header: 89 50 4E 47
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        // Overwrite atomically
        let blue = try makeSolidImage(r: 20, g: 90, b: 200)
        try ScreenshotCodec.savePNG(blue, to: path)
        let data2 = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertEqual(Array(data2.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }
}
