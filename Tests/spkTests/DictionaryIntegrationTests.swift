import AppKit
import XCTest

@testable import Spk

private final class DICSpeech: SpeechSession {
    func startRecording() throws {}
    func stopRecording() {}
}

private final class DIHUD: HUDControlling {
    func show() {}
    func hide() {}
    func hide(after delay: TimeInterval) {}
    func setPhase(_ phase: HUDState) {}
    func setText(_ text: String) {}
    func setLevels(_ levels: [Float]) {}
}

private final class DIInjector: TextInjecting {
    var outcome: InjectionOutcome = .pasted
    private(set) var pasted: [String] = []
    func captureTarget() {}
    func pasteText(_ text: String, keepInClipboard: Bool, completion: ((InjectionOutcome) -> Void)?) {
        pasted.append(text)
        completion?(outcome)
    }
}

private final class DIHistory: HistoryStoring {
    func addEntry(originalText: String, refinedText: String?, audioFilename: String?) {}
}

final class DictionaryIntegrationTests: XCTestCase {
    private func runCoordinator(
        outcome: InjectionOutcome,
        raw: String
    ) -> (pasted: [String], callbackText: String?) {
        let injector = DIInjector()
        injector.outcome = outcome
        var callbackText: String? = nil
        let r = ReplacementRule(
            id: UUID(), sources: ["Aron"], target: "Arion", isEnabled: true,
            source: .manual, createdAt: Date(), updatedAt: Date())
        let coordinator = RecordingCoordinator(
            speech: DICSpeech(),
            hud: DIHUD(),
            injector: injector,
            history: DIHistory(),
            audio: RecordingAudioStore(start: { nil }, stop: { nil }),
            refinement: { text, completion in completion(.success(text)) },
            cleanupEnabled: { false },
            vocabulary: { [] },
            keepInClipboard: { false },
            antiMisclickDelay: { 0 },
            rules: { [r] },
            onTextPasted: { text in callbackText = text }
        )
        coordinator.pressDown()
        coordinator.pressUp()
        coordinator.handleFinal(raw)
        return (injector.pasted, callbackText)
    }

    func testCoordinatorAppliesRulesAndNotifiesLearnerWhenPasted() {
        let result = runCoordinator(outcome: .pasted, raw: "明天和 Aron 对一下")
        XCTAssertEqual(result.pasted.first, "明天和 Arion 对一下")
        XCTAssertEqual(result.callbackText, "明天和 Arion 对一下")
    }

    func testCoordinatorDoesNotNotifyLearnerWhenLeftOnClipboard() {
        let result = runCoordinator(outcome: .leftOnClipboard, raw: "明天和 Aron 对一下")
        XCTAssertNil(result.callbackText)
    }

    func testToastCreatesNonActivatingFloatingPanel() {
        let fakeEvent = LearningEvent(
            id: UUID(), timestamp: Date(), summary: "UnitTestWord",
            addedTermIDs: [], addedRuleIDs: [], modifiedRulesBefore: [], isUndone: false)
        VocabularyToastController.shared.showToast(title: "已记住 UnitTestWord", events: [fakeEvent])
        let panels = NSApp.windows.filter { $0 is NSPanel && $0.isVisible }
        XCTAssertTrue(panels.contains { $0.level == .floating && !$0.canBecomeKey })
        for p in panels { p.orderOut(nil) }
    }

    func testToastPositionDoesNotOverlapDictationHUD() {
        let fakeEvent = LearningEvent(
            id: UUID(), timestamp: Date(), summary: "github",
            addedTermIDs: [], addedRuleIDs: [], modifiedRulesBefore: [], isUndone: false)
        VocabularyToastController.shared.showLearnedGroups([(label: "github", events: [fakeEvent])])
        let panels = NSApp.windows.filter { $0 is NSPanel && $0.isVisible && $0.level == .floating }
        let hudFrame = HUDPanel.shared.frame
        for panel in panels where panel.frame.width < 600 {
            XCTAssertFalse(
                NSIntersectsRect(panel.frame, hudFrame),
                "Learn toast frame \(panel.frame) overlaps HUD frame \(hudFrame)")
            // Enough width for full "已记住 github" + Undo button (no squeezed button).
            XCTAssertGreaterThan(panel.frame.width, 180)
        }
        for p in panels { p.orderOut(nil) }
    }

    func testDictionaryManagerWindowIsResizable() {
        DictionaryManagerWindowController.shared.show()
        guard let window = DictionaryManagerWindowController.shared.window else {
            XCTFail("Manager window missing")
            return
        }
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertEqual(window.minSize.width, 620)
        window.orderOut(nil)
    }

    func testDictionarySettingsTabConfiguration() {
        XCTAssertEqual(SettingsTab.dictionary.width, 560)
        XCTAssertEqual(SettingsTab.dictionary.icon, "character.book.closed")
        XCTAssertFalse(SettingsTab.dictionary.title.isEmpty)
        _ = DictionarySettingsView().body
    }
}
