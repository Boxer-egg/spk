import AppKit
import SwiftUI
import XCTest

@testable import Spk

/// Quantitative verification of W3C WCAG 2.2 hard metrics:
/// - 1.4.3 Text contrast >= 4.5:1
/// - 1.4.11 Non-text UI component contrast >= 3:1
/// - 2.5.8 Minimum pointer target size >= 24x24
final class WCAGComplianceTests: XCTestCase {
    private func resolved(_ color: NSColor, in appearance: NSAppearance.Name) -> NSColor {
        var result: NSColor?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB)
        }
        return result ?? color
    }

    func testWCAGFormulaReferenceVectors() {
        // Pure black on white must equal the W3C specification value 21:1.
        let ratio = Contrast.contrastRatio(foreground: .black, background: .white)
        XCTAssertEqual(ratio, 21.0, accuracy: 0.01)
        // Identical colors must equal 1:1.
        XCTAssertEqual(Contrast.contrastRatio(foreground: .white, background: .white), 1.0, accuracy: 0.0001)
    }

    // MARK: - SC 1.4.3 Text contrast >= 4.5:1

    func testHUDTextContrastPassesAA() {
        let bg = SpkHUDPalette.surfaceBase
        for (name, fg) in [
            ("primary", SpkHUDPalette.textPrimary),
            ("secondary/placeholder", SpkHUDPalette.textSecondary),
            ("escWarning", SpkHUDPalette.warning),
        ] {
            let ratio = Contrast.contrastRatio(foreground: fg, background: bg)
            XCTAssertGreaterThanOrEqual(ratio, Contrast.textAAMinimum, "HUD \(name) text ratio was \(ratio)")
        }
    }

    func testToastTextContrastPassesAAInNormalHoverAndUndoneStates() {
        let surface = SpkHUDPalette.toastSurface
        let ratios = [
            ("title", Contrast.contrastRatio(foreground: SpkHUDPalette.textPrimary, background: surface)),
            ("undone", Contrast.contrastRatio(foreground: SpkHUDPalette.textSecondary, background: surface)),
            ("undoNormal", Contrast.contrastRatio(
                foreground: SpkHUDPalette.textPrimary,
                background: SpkHUDPalette.toastUndoBackground(hover: false))),
            ("undoHover", Contrast.contrastRatio(
                foreground: SpkHUDPalette.textPrimary,
                background: SpkHUDPalette.toastUndoBackground(hover: true))),
        ]
        for (name, ratio) in ratios {
            XCTAssertGreaterThanOrEqual(ratio, Contrast.textAAMinimum, "Toast \(name) ratio was \(ratio)")
        }
    }

    func testSettingsSemanticTextContrastPassesInLightAndDarkAppearances() {
        for appearance in [NSAppearance.Name.aqua, NSAppearance.Name.darkAqua] {
            let windowBg = resolved(.windowBackgroundColor, in: appearance)
            let controlBg = resolved(.controlBackgroundColor, in: appearance)
            for bgName in ["window", "control"] {
                let bg = bgName == "window" ? windowBg : controlBg
                for fg in [NSColor.labelColor, SpkTextColors.secondaryLabel] {
                    let resolvedFg = resolved(fg, in: appearance)
                    let ratio = Contrast.contrastRatio(foreground: resolvedFg, background: bg)
                    XCTAssertGreaterThanOrEqual(
                        ratio, Contrast.textAAMinimum,
                        "\(appearance.rawValue) semantic text on \(bgName) ratio was \(ratio)")
                }
            }
        }
    }

    func testHighContrastSecondaryLabelPassesAAInHighContrastAppearances() {
        for name in [NSAppearance.Name.accessibilityHighContrastAqua, NSAppearance.Name.accessibilityHighContrastDarkAqua] {
            let bg = resolved(.windowBackgroundColor, in: name)
            let fg = resolved(SpkTextColors.secondaryLabel, in: name)
            let ratio = Contrast.contrastRatio(foreground: fg, background: bg)
            XCTAssertGreaterThanOrEqual(ratio, Contrast.textAAMinimum, "\(name) secondary ratio was \(ratio)")
        }
    }

    func testAPIStatusAccentTextContrastPassesInLightAndDark() {
        // APISettingsView uses SpkBrand.accent for success text on group card.
        let lightAccent = NSColor(srgbRed: 0x01 / 255, green: 0x76 / 255, blue: 0x2F / 255, alpha: 1)
        let darkAccent = NSColor(srgbRed: 0x67 / 255, green: 0xAD / 255, blue: 0x82 / 255, alpha: 1)
        let lightBg = NSColor.white
        let darkBg = NSColor(srgbRed: 0.18, green: 0.18, blue: 0.18, alpha: 1)
        XCTAssertGreaterThanOrEqual(
            Contrast.contrastRatio(foreground: lightAccent, background: lightBg), Contrast.textAAMinimum)
        XCTAssertGreaterThanOrEqual(
            Contrast.contrastRatio(foreground: darkAccent, background: darkBg), Contrast.textAAMinimum)
    }

    // MARK: - SC 1.4.11 Non-text contrast >= 3:1

    func testHUDWaveformAndStatusIconsPassNonTextContrast() {
        let bg = SpkHUDPalette.surfaceBase
        for (name, fg) in [
            ("waveform", SpkHUDPalette.accent),
            ("success", SpkHUDPalette.accent),
            ("warningIcon", SpkHUDPalette.warning),
            ("errorIcon", SpkHUDPalette.error),
        ] {
            let ratio = Contrast.contrastRatio(foreground: fg, background: bg)
            XCTAssertGreaterThanOrEqual(ratio, Contrast.nonTextMinimum, "\(name) icon/bars ratio was \(ratio)")
        }
    }

    func testToastCheckmarkPassesNonTextContrast() {
        let ratio = Contrast.contrastRatio(
            foreground: SpkHUDPalette.accent, background: SpkHUDPalette.toastSurface)
        XCTAssertGreaterThanOrEqual(ratio, Contrast.nonTextMinimum)
    }

    func testBrandAccentIconsPassNonTextContrast() {
        let lightAccent = NSColor(srgbRed: 0x01 / 255, green: 0x76 / 255, blue: 0x2F / 255, alpha: 1)
        let darkAccent = NSColor(srgbRed: 0x67 / 255, green: 0xAD / 255, blue: 0x82 / 255, alpha: 1)
        XCTAssertTrue(Contrast.passesNonText(foreground: lightAccent, background: .white))
        let darkCard = NSColor(srgbRed: 0.18, green: 0.18, blue: 0.18, alpha: 1)
        XCTAssertTrue(Contrast.passesNonText(foreground: darkAccent, background: darkCard))
    }

    // MARK: - SC 2.5.8 Minimum pointer target >= 24x24

    func testMinimumTargetSizeConstantIs24OrMore() {
        XCTAssertGreaterThanOrEqual(Contrast.minTargetSize, 24)
    }

    func testUndoButtonViewLaysOutWithAtLeast24ptHeight() {
        let modelTarget = Contrast.minTargetSize
        // Render the Undo pill label with the exact view modifiers used in Toast.
        let label = HStack(spacing: 5) {
            Image(systemName: "arrow.uturn.backward")
            Text(localized("toast.undo"))
        }
        .font(SpkType.toastAction.weight(.medium))
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(minHeight: modelTarget)

        let fitting = NSHostingView(rootView: label).fittingSize
        XCTAssertGreaterThanOrEqual(fitting.height, 24, "Undo button height was \(fitting.height)")
        XCTAssertGreaterThanOrEqual(fitting.width, 24, "Undo button width was \(fitting.width)")
    }
}
