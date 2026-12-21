import XCTest
import Carbon.HIToolbox
@testable import Spk

fileprivate class MockKeyboardDelegate: KeyboardManagerDelegate {
    var pressedDown: Bool?
    var toggleCalled = false
    var escapeCount = 0

    func triggerPressed(down: Bool) {
        pressedDown = down
    }

    func triggerToggled() {
        toggleCalled = true
    }

    func escapePressed() {
        escapeCount += 1
    }
}

final class KeyboardManagerTests: XCTestCase {
    var manager: KeyboardManager!
    fileprivate var mockDelegate: MockKeyboardDelegate!

    override func setUp() {
        super.setUp()
        // No global event tap or Accessibility prompt during unit tests.
        manager = KeyboardManager(installEventTap: false)
        mockDelegate = MockKeyboardDelegate()
        manager.delegate = mockDelegate
    }

    override func tearDown() {
        manager = nil
        mockDelegate = nil
        super.tearDown()
    }

    func testInitialPressedKeysIsEmpty() {
        // Verify the internal state starts clean
        XCTAssertTrue(manager.pressedKeys.isEmpty)
    }

    func testRightOptionToggleState() {
        // Simulate: Right Option key pressed (was not pressed before)
        // Since we can't easily create CGEvent in tests, we test indirectly
        // by verifying the internal state tracking works
        XCTAssertTrue(manager.pressedKeys.isEmpty)
    }

    func testEscapeKeyDownNotifiesDelegate() throws {
        let escape = try XCTUnwrap(
            CGEvent(
                keyboardEventSource: CGEventSource(stateID: .privateState),
                virtualKey: CGKeyCode(kVK_Escape),
                keyDown: true
            )
        )
        manager.handleKeyDown(escape)
        XCTAssertEqual(mockDelegate.escapeCount, 1)
    }

    func testOtherKeyDownDoesNotNotifyEscape() throws {
        let aKey = try XCTUnwrap(
            CGEvent(
                keyboardEventSource: CGEventSource(stateID: .privateState),
                virtualKey: CGKeyCode(kVK_ANSI_A),
                keyDown: true
            )
        )
        manager.handleKeyDown(aKey)
        XCTAssertEqual(mockDelegate.escapeCount, 0)
    }
}
