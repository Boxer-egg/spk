import AppKit

/// W3C WCAG 2.x contrast calculations (relative luminance + contrast ratio).
/// Handles translucent foreground colors by compositing them over the given
/// (opaque) background color before computing luminance.
enum Contrast {
    /// WCAG 2.1 / 2.2 SC 1.4.3 minimum contrast for normal text.
    static let textAAMinimum: Double = 4.5
    /// WCAG 2.1 / 2.2 SC 1.4.11 minimum contrast for non-text UI components.
    static let nonTextMinimum: Double = 3.0
    /// WCAG 2.2 SC 2.5.8 minimum pointer target size (CSS points).
    static let minTargetSize: CGFloat = 24

    static func contrastRatio(foreground: NSColor, background: NSColor) -> Double {
        guard let fg = foreground.usingColorSpace(.sRGB),
            let bg = background.usingColorSpace(.sRGB)
        else { return 1 }

        let a = CGFloat(fg.alphaComponent)
        let r = srgbToLinear(Double(fg.redComponent * a + bg.redComponent * (1 - a)))
        let g = srgbToLinear(Double(fg.greenComponent * a + bg.greenComponent * (1 - a)))
        let b = srgbToLinear(Double(fg.blueComponent * a + bg.blueComponent * (1 - a)))

        let l1 = relativeLuminance(r: r, g: g, b: b)
        let l2 = relativeLuminance(
            r: srgbToLinear(Double(bg.redComponent)),
            g: srgbToLinear(Double(bg.greenComponent)),
            b: srgbToLinear(Double(bg.blueComponent)))

        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func passesTextAA(foreground: NSColor, background: NSColor) -> Bool {
        contrastRatio(foreground: foreground, background: background) >= textAAMinimum
    }

    static func passesNonText(foreground: NSColor, background: NSColor) -> Bool {
        contrastRatio(foreground: foreground, background: background) >= nonTextMinimum
    }

    private static func srgbToLinear(_ channel: Double) -> Double {
        let c = min(1, max(0, channel))
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

/// Shared colors for HUD surfaces and foreground elements so runtime drawing
/// and WCAG unit tests reference the exact same palette values.
enum SpkHUDPalette {
    /// Deterministic dark floor blended over the HUD material so contrast is
    /// guaranteed regardless of desktop wallpaper behind the window.
    static let surfaceBase = NSColor(srgbRed: 0.09, green: 0.09, blue: 0.09, alpha: 1)
    static let textPrimary = NSColor.white
    static let textSecondary = NSColor(white: 1.0, alpha: 0.82)
    static let accent = NSColor(srgbRed: 0x67 / 255, green: 0xAD / 255, blue: 0x82 / 255, alpha: 1)
    static let warning = NSColor(srgbRed: 1.0, green: 0.63, blue: 0.12, alpha: 1)
    static let error = NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 1)

    static let toastSurface = NSColor(srgbRed: 0x16 / 255, green: 0x16 / 255, blue: 0x14 / 255, alpha: 1)
    static let toastUndoFill = NSColor(white: 1.0, alpha: 0.14)
    static let toastUndoHoverFill = NSColor(white: 1.0, alpha: 0.24)

    /// Solid background color of the Undo button pill over the toast capsule.
    static func toastUndoBackground(hover: Bool) -> NSColor {
        blend(toastUndoFill(hover: hover), over: toastSurface)
    }

    private static func toastUndoFill(hover: Bool) -> NSColor {
        hover ? toastUndoHoverFill : toastUndoFill
    }

    static func blend(_ fg: NSColor, over bg: NSColor) -> NSColor {
        let f = fg.usingColorSpace(.sRGB) ?? fg
        let b = bg.usingColorSpace(.sRGB) ?? bg
        let alpha = CGFloat(f.alphaComponent)
        return NSColor(
            srgbRed: CGFloat(f.redComponent) * alpha + CGFloat(b.redComponent) * (1 - alpha),
            green: CGFloat(f.greenComponent) * alpha + CGFloat(b.greenComponent) * (1 - alpha),
            blue: CGFloat(f.blueComponent) * alpha + CGFloat(b.blueComponent) * (1 - alpha),
            alpha: 1)
    }
}

/// Secondary text colors verified to meet WCAG AA (>= 4.5:1) over macOS window
/// and control backgrounds in light, dark and increased-contrast appearances
/// (Apple's built-in secondaryLabelColor measures ~3.95:1 in light Aqua mode).
enum SpkTextColors {
    static let secondaryLabel = NSColor(name: nil) { appearance in
        let isHighContrast = appearance.name.rawValue.lowercased().contains("highcontrast")
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor(white: isHighContrast ? 0.84 : 0.72, alpha: 1)
        }
        return NSColor(white: isHighContrast ? 0.24 : 0.35, alpha: 1)
    }
}
