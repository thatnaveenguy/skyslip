import Foundation

/// An sRGB colour, 0...1 per channel.
public struct RGB: Equatable, Sendable {
    public var r: Double, g: Double, b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    /// "#2C47D8" or "2C47D8". Anything else is black.
    public init(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self.init(r: 0, g: 0, b: 0)
            return
        }
        self.init(
            r: Double((value >> 16) & 0xFF) / 255,
            g: Double((value >> 8) & 0xFF) / 255,
            b: Double(value & 0xFF) / 255
        )
    }

    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// Mixed with black, as CSS `color-mix(in oklab, <colour> <amount>, #000)` does.
    /// Black is the origin in OKLab, so mixing towards it scales L, a and b.
    public func mixedWithBlack(keeping amount: Double) -> RGB {
        var lab = OKLab(self)
        lab.l *= amount; lab.a *= amount; lab.b *= amount
        return lab.rgb
    }

    /// The colour at another OKLCH lightness, its chroma scaled, its hue kept:
    /// CSS `oklch(from <colour> <lightness> calc(c * <chromaScale>) h)`.
    /// Channels that land outside sRGB are clipped.
    public func withLightness(_ lightness: Double, chromaScale: Double) -> RGB {
        var lab = OKLab(self)
        lab.l = lightness
        lab.a *= chromaScale
        lab.b *= chromaScale
        let rgb = lab.rgb
        func clip(_ v: Double) -> Double { min(max(v, 0), 1) }
        return RGB(r: clip(rgb.r), g: clip(rgb.g), b: clip(rgb.b))
    }

    /// A section's colour bright enough to read on its own dark posters: at
    /// OKLCH lightness 0.82, a little more saturated.
    public var highlight: RGB { withLightness(0.82, chromaScale: 1.15) }

    /// The share of a shade a poster keeps when it's darkened.
    public static let darkModeMix = 0.86

    /// WCAG relative luminance: 0 for black, 1 for white.
    public var luminance: Double {
        0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

/// An sRGB channel with its gamma taken off.
private func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }

/// OKLab, for mixing colours the way CSS `color-mix(in oklab, …)` does.
struct OKLab {
    var l: Double, a: Double, b: Double

    init(_ c: RGB) {
        let r = linear(c.r), g = linear(c.g), b = linear(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        self.l = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        self.a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        self.b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    }

    var rgb: RGB {
        let l = pow(self.l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(self.l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(self.l - 0.0894841775 * a - 1.2914855480 * b, 3)
        func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return RGB(
            r: gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            g: gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            b: gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        )
    }
}
