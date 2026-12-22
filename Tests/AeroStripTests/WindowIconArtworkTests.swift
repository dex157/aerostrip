import CoreGraphics
import Testing
@testable import AeroStrip

struct WindowIconArtworkTests {
    @Test(arguments: [true, false])
    func separatesMarkFromLightAndColoredBackgrounds(white: Bool) throws {
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let visible = CGRect(x: 0, y: 0, width: 1, height: 1)
        context.setFillColor(CGColor(red: white ? 0.96 : 0, green: white ? 0.96 : 0.5, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        #expect(WindowIconArtwork.extract(from: context, visible: visible) == nil)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 24, width: 24, height: 16))
        let artwork = try #require(WindowIconArtwork.extract(from: context, visible: visible))
        #expect(artwork.isNearWhite == white)
        #expect(artwork.mark.width == 26 && artwork.mark.height == 18)
    }
}
