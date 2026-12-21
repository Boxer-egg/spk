import XCTest

@testable import Spk

private final class FakeSpeech: SpeechSession {
    var startError: Error?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func startRecording() throws {
        startCount += 1
        if let startError { throw startError }
    }

    func stopRecording() {
        stopCount += 1
    }
}

private final class FakeHUD: HUDControlling {
    private(set) var showCount = 0
    private(set) var hideCount = 0
    private(set) var phases: [HUDState] = []
    private(set) var texts: [String] = []
    private(set) var lastHideDelay: TimeInterval?
    private(set) var lastLevels: [Float]?

    func show() { showCount += 1 }
    func hide() { hideCount += 1 }
    func hide(after delay: TimeInterval) { lastHideDelay = delay }
    func setPhase(_ phase: HUDState) { phases.append(phase) }
    func setText(_ text: String) { texts.append(text) }
    func setLevels(_ levels: [Float]) { lastLevels = levels }
}

private final class FakeInjector: TextInjecting {
    private(set) var captureCount = 0
    private(set) var pasted: [(text: String, keep: Bool)] = []
    var outcome: InjectionOutcome = .pasted

    func captureTarget() { captureCount += 1 }

    func pasteText(
        _ text: String, keepInClipboard: Bool, completion: ((InjectionOutcome) -> Void)?
    ) {
        pasted.append((text, keepInClipboard))
        completion?(outcome)
    }
}

private final class FakeHistory: HistoryStoring {
    private(set) var entries: [(original: String, refined: String?, audio: String?)] = []

    func addEntry(originalText: String, refinedText: String?, audioFilename: String?) {
        entries.append((originalText, refinedText, audioFilename))
    }
}

final class RecordingCoordinatorTests: XCTestCase {
    private var speech: FakeSpeech!
    private var hud: FakeHUD!
    private var injector: FakeInjector!
    private var history: FakeHistory!
    private var coordinator: RecordingCoordinator!

    private func makeCoordinator(
        antiMisclickDelay: TimeInterval = 0,
        cleanupEnabled: Bool = false,
        vocabulary: [String] = [],
        keepInClipboard: Bool = false,
        refinement: @escaping (String) -> Result<String, Error> = { .success($0) }
    ) -> RecordingCoordinator {
        speech = FakeSpeech()
        hud = FakeHUD()
        injector = FakeInjector()
        history = FakeHistory()

        return RecordingCoordinator(
            speech: speech,
            hud: hud,
            injector: injector,
            history: history,
            audio: RecordingAudioStore(start: { nil }, stop: { nil }),
            refinement: { text, completion in completion(refinement(text)) },
            cleanupEnabled: { cleanupEnabled },
            vocabulary: { vocabulary },
            keepInClipboard: { keepInClipboard },
            antiMisclickDelay: { antiMisclickDelay }
        )
    }

    func testPressDownStartsRecordingAndShowsHUD() {
        coordinator = makeCoordinator()

        coordinator.pressDown()

        XCTAssertEqual(coordinator.state, .recording)
        XCTAssertEqual(speech.startCount, 1)
        XCTAssertEqual(hud.showCount, 1)
        XCTAssertEqual(injector.captureCount, 1)
        XCTAssertEqual(hud.phases, [.listening])
    }

    func testFullFlowInsertsRefinedTextAndSavesHistory() {
        coordinator = makeCoordinator(refinement: { .success($0 + "!") })

        coordinator.pressDown()
        coordinator.pressUp()
        coordinator.handleFinal("hello world")

        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertEqual(injector.pasted.count, 1)
        XCTAssertEqual(injector.pasted.first?.text, "hello world!")
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.original, "hello world")
        XCTAssertEqual(history.entries.first?.refined, "hello world!")
        XCTAssertTrue(hud.phases.contains(.success))
    }

    func testShortPressIsDiscardedAsAMisclick() {
        coordinator = makeCoordinator(antiMisclickDelay: 1)

        coordinator.pressDown()
        coordinator.pressUp()

        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertEqual(hud.showCount, 0)
        XCTAssertTrue(injector.pasted.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(speech.stopCount, 1)
    }

    func testEscapeNeedsTwoPressesWithinTheWindow() {
        coordinator = makeCoordinator()
        coordinator.pressDown()

        coordinator.handleEscape()
        XCTAssertEqual(coordinator.state, .recording)
        XCTAssertTrue(hud.phases.contains(.confirmCancel))
        XCTAssertTrue(injector.pasted.isEmpty)

        coordinator.handleEscape()
        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertTrue(injector.pasted.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testResultArrivingWhileRecordingIsTreatedAsAStop() {
        coordinator = makeCoordinator()
        coordinator.pressDown()

        // The recognizer finished on its own (long silence, say).
        coordinator.handleFinal("hello")

        XCTAssertEqual(injector.pasted.first?.text, "hello")
        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertEqual(speech.stopCount, 1)
    }

    func testResultArrivingAfterCancelIsIgnored() {
        coordinator = makeCoordinator()
        coordinator.pressDown()

        coordinator.cancel()
        coordinator.handleFinal("too late")

        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertTrue(injector.pasted.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testEmptyTranscriptIsNotInserted() {
        coordinator = makeCoordinator()
        coordinator.pressDown()
        coordinator.pressUp()

        coordinator.handleFinal("  \n ")

        XCTAssertTrue(injector.pasted.isEmpty)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(coordinator.state, .idle)
    }

    func testDeterministicCleanupRunsBeforeRefinement() {
        coordinator = makeCoordinator(cleanupEnabled: true, vocabulary: ["Frigade"])

        coordinator.pressDown()
        coordinator.pressUp()
        coordinator.handleFinal("um, brigade is great")

        XCTAssertEqual(injector.pasted.first?.text, "Frigade is great")
        // The raw transcript is what history calls "original".
        XCTAssertEqual(history.entries.first?.original, "um, brigade is great")
        XCTAssertEqual(history.entries.first?.refined, "Frigade is great")
    }

    func testRefinementFailureStillInsertsTheCleanedText() {
        coordinator = makeCoordinator(
            cleanupEnabled: true,
            refinement: { _ in .failure(NSError(domain: "test", code: 1)) })

        coordinator.pressDown()
        coordinator.pressUp()
        coordinator.handleFinal("um hello")

        XCTAssertEqual(injector.pasted.first?.text, "Hello")
        XCTAssertTrue(hud.phases.contains(.error))
    }

    func testStartFailureShowsAnErrorInsteadOfFailingSilently() {
        coordinator = makeCoordinator()
        speech.startError = NSError(domain: "test", code: 1)

        coordinator.pressDown()

        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertEqual(hud.showCount, 1)
        XCTAssertEqual(hud.phases.last, .error)
        XCTAssertNotNil(hud.lastHideDelay)
        XCTAssertTrue(injector.pasted.isEmpty)
    }

    func testSecureInputBlockedPasteShowsAHint() {
        coordinator = makeCoordinator()
        injector.outcome = .blockedBySecureInput("Terminal")

        coordinator.pressDown()
        coordinator.pressUp()
        coordinator.handleFinal("hello")

        XCTAssertTrue(hud.phases.contains(.error))
        XCTAssertEqual(hud.texts.last, localized("hud.pasteBlockedSecureInput"))
    }

    func testStateChangesAreReportedInOrder() {
        coordinator = makeCoordinator()
        var states: [RecordingCoordinator.State] = []
        coordinator.onStateChanged = { states.append($0) }

        coordinator.pressDown()
        coordinator.pressUp()
        coordinator.handleFinal("hello")

        XCTAssertEqual(states, [.recording, .transcribing, .inserting, .idle])
    }
}
