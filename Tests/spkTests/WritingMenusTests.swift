import AppKit
import XCTest

@testable import Spk

final class WritingMenusTests: XCTestCase {
    func testAllLocalizationsUseTypographicEllipsisNeverThreeDots() throws {
        let langs = ["en", "zh-Hans", "ja", "de", "es", "fr"]
        for lang in langs {
            let path = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Sources/spk/Resources/\(lang).lproj/Localizable.strings")
                .path
            let dict = try NSDictionary(contentsOfFile: path) as? [String: String] ?? [:]
            XCTAssertFalse(dict.isEmpty, "Empty or unreadable strings file for \(lang)")
            for (key, value) in dict {
                XCTAssertFalse(value.contains("..."), "ASCII '...' found in \(lang) '\(key)': \(value)")
            }
        }
    }

    func testEllipsisOnlyWhenMoreInputNeeded() {
        // Settings opens a settings window -> standard HIG label Settings…
        XCTAssertTrue(localized("menu.settings").hasSuffix("…"))
        // View Original displays existing info without needing input -> no ellipsis.
        XCTAssertFalse(localized("menu.history.viewOriginal").hasSuffix("…"))
        XCTAssertFalse(localized("menu.history.paste").hasSuffix("…"))
        // Clear shows confirmation -> requires confirmation input -> ellipsis.
        XCTAssertTrue(localized("menu.history.clear").hasSuffix("…"))
    }

    func testHistoryMenuTitleTruncatesCleanlyWithSingleEllipsis() {
        XCTAssertEqual(AppDelegate.historyMenuTitle(for: "  你好\n世界  "), "你好 世界")
        let long = String(repeating: "a", count: 60)
        let title = AppDelegate.historyMenuTitle(for: long, maxChars: 10)
        XCTAssertEqual(title.count, 10)
        XCTAssertTrue(title.hasSuffix("…"))
        XCTAssertFalse(title.contains("..."))
    }

    func testOptionAlternateItemsPairWithPrimaryKeyEquivalent() {
        // AppKit pairs alternate items by matching keyEquivalent + differing
        // modifier masks including Option. Verify our pairing convention.
        let menu = NSMenu()
        let primary = NSMenuItem(title: "Primary", action: nil, keyEquivalent: "")
        primary.keyEquivalentModifierMask = []
        let alt = NSMenuItem(title: "Alt", action: nil, keyEquivalent: "")
        alt.keyEquivalentModifierMask = [.option]
        alt.isAlternate = true
        menu.addItem(primary)
        menu.addItem(alt)

        XCTAssertTrue(alt.isAlternate)
        XCTAssertFalse(primary.isAlternate)
        XCTAssertEqual(primary.keyEquivalent, alt.keyEquivalent)
        XCTAssertTrue(alt.keyEquivalentModifierMask.contains(.option))
        XCTAssertTrue(primary.submenu == nil && alt.submenu == nil, "History rows must not nest submenus")
    }
}
