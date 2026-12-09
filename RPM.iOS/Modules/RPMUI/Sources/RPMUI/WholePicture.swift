import CoreGraphics
import Foundation

/// A wide picture made into a card's photograph without losing its sides: the picture whole across
/// the card's width, ``Ask/top`` points from the top, on a field of one colour that fills the rest
/// of the card. The colour is the average of the picture's edge, where a banner picture has its
/// background, so the picture seems to go on into it. The picture's foot fades into the field, and
/// the card's blur toward its foot then runs on from there.
///
/// A station group's page draws its banner picture so (``HomeBannerView/StationPicture/whole``):
/// cut to fill a card this shape, a picture with the group's name written across it would lose the
/// ends of the name. The Android apps' `readWholePicture`.
enum WholePicture {
    /// The card the picture is made for, in points, and the screen's scale.
    struct Ask: Sendable {
        let width: Double
        let height: Double

        /// How far below the card's top the picture starts: the status bar.
        let top: Double

        let scale: Double
    }

    /// How wide a copy of the picture its edge colour is read from.
    private static let edgePixels = 64

    /// How much of the picture's height, from its foot, fades into the field under it.
    private static let fade = 0.3

    /// The card's photograph, as many pixels as the card has, or nil where it cannot be made.
    static func make(_ picture: CGImage, _ ask: Ask) -> CGImage? {
        let scale = max(1, ask.scale)
        let width = Int((ask.width * scale).rounded())
        let height = Int((ask.height * scale).rounded())
        guard width > 0, height > 0, picture.width > 0, picture.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let field = edgeColour(picture, space: space)
        context.setFillColor(field)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Core Graphics counts from the bottom: the picture's top is `top` below the card's top.
        let tall = Double(picture.height) * Double(width) / Double(picture.width)
        let foot = Double(height) - ask.top * scale - tall
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: foot, width: Double(width), height: tall))

        // The field's colour over the picture's foot, from nothing to whole, so the picture has no
        // hard lower edge. Nothing is drawn outside the two points.
        if let clear = field.copy(alpha: 0),
           let gradient = CGGradient(colorsSpace: space, colors: [clear, field] as CFArray,
                                     locations: [0, 1]) {
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: 0, y: foot + tall * fade),
                                       end: CGPoint(x: 0, y: foot),
                                       options: [])
        }
        return context.makeImage()
    }

    /// The average colour of the pixels along the picture's four edges, opaque, read from a copy
    /// ``edgePixels`` wide.
    private static func edgeColour(_ picture: CGImage, space: CGColorSpace) -> CGColor {
        let fallback = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let width = edgePixels
        let height = max(2, edgePixels * picture.height / max(1, picture.width))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return fallback }

        var red = 0, green = 0, blue = 0, counted = 0
        func add(_ x: Int, _ y: Int) {
            let at = (y * width + x) * 4
            red += Int(pixels[at])
            green += Int(pixels[at + 1])
            blue += Int(pixels[at + 2])
            counted += 1
        }
        for x in 0..<width {
            add(x, 0)
            add(x, height - 1)
        }
        for y in 1..<(height - 1) {
            add(0, y)
            add(width - 1, y)
        }
        guard counted > 0 else { return fallback }
        return CGColor(srgbRed: CGFloat(red) / CGFloat(counted * 255),
                       green: CGFloat(green) / CGFloat(counted * 255),
                       blue: CGFloat(blue) / CGFloat(counted * 255), alpha: 1)
    }
}
