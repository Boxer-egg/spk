import XCTest

@testable import Spk

final class ClipboardManagerTests: XCTestCase {
    private var testPasteboard: NSPasteboard!
    private var manager: ClipboardManager!
    private var keystrokeCount = 0
    private var isTrusted = true
    private var isSecureInput = false
    private var systemClipboardChangeCount = 0

    override func setUp() {
        super.setUp()
        // Use an isolated in-memory pasteboard and a stubbed keystroke sender.
        // Unit tests must NEVER touch NSPasteboard.general or post real ⌘V
        // events into whatever app the user has focused.
        systemClipboardChangeCount = NSPasteboard.general.changeCount
        testPasteboard = NSPasteboard(name: NSPasteboard.Name("com.spk.tests.\(UUID().uuidString)"))
        keystrokeCount = 0
        isTrusted = true
        isSecureInput = false
        manager = ClipboardManager(
            pasteboard: testPasteboard,
            isAccessibilityTrusted: { [weak self] in self?.isTrusted ?? false },
            isSecureInputEnabled: { [weak self] in self?.isSecureInput ?? false },
            secureInputHolderName: { "TestApp" },
            frontmostApplication: { nil },
            postPasteKeystroke: { [weak self] in self?.keystrokeCount += 1 }
        )
    }

    override func tearDown() {
        XCTAssertEqual(
            NSPasteboard.general.changeCount, systemClipboardChangeCount,
            "Unit tests must not modify the system pasteboard")
        testPasteboard.clearContents()
        manager = nil
        testPasteboard = nil
        super.tearDown()
    }

    func testPasteSetsClipboardContentAndRequestsPaste() async throws {
        let outcome = await paste("pasted_content", keepInClipboard: true)
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(testPasteboard.string(forType: .string), "pasted_content")
        XCTAssertEqual(keystrokeCount, 1)
    }

    func testKeepInClipboardPreservesContent() async throws {
        testPasteboard.clearContents()
        testPasteboard.setString("original_content", forType: .string)

        _ = await paste("pasted_content", keepInClipboard: true)
        try await Task.sleep(nanoseconds: 700_000_000)

        XCTAssertEqual(testPasteboard.string(forType: .string), "pasted_content")
        XCTAssertEqual(keystrokeCount, 1)
    }

    func testRestoreOriginalContent() async throws {
        testPasteboard.clearContents()
        testPasteboard.setString("original_content_for_restore", forType: .string)

        let outcome = await paste("pasted_content_to_be_restored", keepInClipboard: false)
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(testPasteboard.string(forType: .string), "pasted_content_to_be_restored")

        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(testPasteboard.string(forType: .string), "original_content_for_restore")
    }

    func testDoesNotOverwriteUserClipboardChanges() async throws {
        testPasteboard.clearContents()
        testPasteboard.setString("original_before_paste", forType: .string)

        _ = await paste("pasted_content", keepInClipboard: false)
        testPasteboard.clearContents()
        testPasteboard.setString("user_copied_this", forType: .string)

        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(testPasteboard.string(forType: .string), "user_copied_this")
    }

    func testMissingAccessibilityLeavesTextWithoutPostingKeystroke() async throws {
        isTrusted = false
        let outcome = await paste("pasted_content", keepInClipboard: true)

        XCTAssertEqual(outcome, .leftOnClipboard)
        XCTAssertEqual(keystrokeCount, 0)
        XCTAssertEqual(testPasteboard.string(forType: .string), "pasted_content")
    }

    func testSecureInputBlocksKeystroke() async throws {
        isSecureInput = true
        let outcome = await paste("pasted_content", keepInClipboard: true)

        XCTAssertEqual(outcome, .blockedBySecureInput("TestApp"))
        XCTAssertEqual(keystrokeCount, 0)
        XCTAssertEqual(testPasteboard.string(forType: .string), "pasted_content")
    }

    // MARK: - Helpers

    private func paste(_ text: String, keepInClipboard: Bool) async -> InjectionOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                self.manager.pasteText(text, keepInClipboard: keepInClipboard) { outcome in
                    continuation.resume(returning: outcome)
                }
            }
        }
    }
}
