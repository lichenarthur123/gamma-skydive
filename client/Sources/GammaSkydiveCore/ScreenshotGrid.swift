import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// Optional coordinate grid overlay for screenshots sent to the model.
/// Pure function: decodes a JPEG, draws grid lines and pixel labels, and
/// re-encodes at the original pixel dimensions so model coordinates still
/// match the screenshot coordinate system.
public enum ScreenshotGrid {
    public static let interval = 100
    public static let defaultQuality = 0.7

    public static func overlay(jpeg: Data, quality: Double = defaultQuality,
                               gridInterval: Int = interval) -> Data?
    {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        drawGrid(in: context, width: width, height: height, interval: max(1, gridInterval))
        guard let composited = context.makeImage() else { return nil }
        let output = CFDataCreateMutable(nil, 0)!
        guard let destination = CGImageDestinationCreateWithData(
            output, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        let properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, composited, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private static func drawGrid(in context: CGContext, width: Int, height: Int, interval: Int) {
        context.saveGState()
        context.setShouldAntialias(false)
        context.setLineWidth(1)
        context.setStrokeColor(CGColor(red: 0.42, green: 0.54, blue: 0.72, alpha: 0.35))
        for x in stride(from: 0, to: width, by: interval) {
            let cgX = CGFloat(x) + 0.5
            context.move(to: CGPoint(x: cgX, y: 0))
            context.addLine(to: CGPoint(x: cgX, y: CGFloat(height)))
        }
        for y in stride(from: 0, to: height, by: interval) {
            let cgY = CGFloat(height - y) - 0.5
            context.move(to: CGPoint(x: 0, y: cgY))
            context.addLine(to: CGPoint(x: CGFloat(width), y: cgY))
        }
        context.strokePath()
        context.restoreGState()

        let font = CTFontCreateWithName("HelveticaNeue" as CFString, 12, nil)
        for x in stride(from: 0, to: width, by: interval) {
            drawLabel(String(x), in: context,
                      at: CGPoint(x: CGFloat(x) + 4, y: CGFloat(height) - 16), font: font)
        }
        for y in stride(from: interval, to: height, by: interval) {
            drawLabel(String(y), in: context,
                      at: CGPoint(x: 4, y: CGFloat(height - y) - 16), font: font)
        }
    }

    private static func drawLabel(_ text: String, in context: CGContext,
                                  at origin: CGPoint, font: CTFont)
    {
        let shadow = CGColor(red: 0, green: 0, blue: 0, alpha: 0.38)
        let fill = CGColor(red: 1, green: 1, blue: 1, alpha: 0.72)
        let passes: [(CGPoint, CGColor)] = [(CGPoint(x: 0.75, y: -0.75), shadow),
                                            (.zero, fill)]
        for (offset, color) in passes {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]
            let attributed = NSAttributedString(string: text, attributes: attributes)
            let line = CTLineCreateWithAttributedString(attributed)
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }
}
