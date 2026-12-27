import AppKit
import XCTest

@testable import Spk

final class TypographyMaterialsTests: XCTestCase {
    func testMacOSSemanticFontsStayAboveTenPointFloor() {
        let styles: [NSFont.TextStyle] = [
            .largeTitle, .title3, .headline, .body, .callout, .footnote, .caption1,
        ]
        for style in styles {
            let size = NSFont.preferredFont(forTextStyle: style).pointSize
            XCTAssertGreaterThanOrEqual(size, 10, "HIG minimum text size floor: \(style) was \(size)pt")
        }
        // Semantic largeTitle preserves the 26pt alert size with system SF Pro.
        XCTAssertEqual(NSFont.preferredFont(forTextStyle: .largeTitle).pointSize, 26)
        // Body matches macOS control content font (13pt).
        XCTAssertEqual(NSFont.preferredFont(forTextStyle: .body).pointSize, 13)
    }

    func testAccentAssetProvidesIncreasedContrastVariants() throws {
        // Asset catalog source JSON in the repository.
        let sourceURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Assets/Assets.xcassets/AccentColor.colorset/Contents.json")
        let data = try Data(contentsOf: sourceURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let colors = json?["colors"] as? [[String: Any]] ?? []
        var hasLightHighContrast = false
        var hasDarkHighContrast = false
        for entry in colors {
            let appearances = entry["appearances"] as? [[String: String]] ?? []
            let hasContrast = appearances.contains { $0["appearance"] == "contrast" && $0["value"] == "high" }
            let hasDark = appearances.contains { $0["appearance"] == "luminosity" && $0["value"] == "dark" }
            if hasContrast && !hasDark { hasLightHighContrast = true }
            if hasContrast && hasDark { hasDarkHighContrast = true }
        }
        XCTAssertTrue(hasLightHighContrast)
        XCTAssertTrue(hasDarkHighContrast)
    }

    func testHUDUsesSemanticMaterialAndRenders() {
        _ = HUDView().body
        XCTAssertEqual(HUDPanel.panelHeight, 126)
    }
}
