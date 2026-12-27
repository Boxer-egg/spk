import AVFoundation
import Speech
import XCTest

@testable import Spk

final class PermissionFlowTests: XCTestCase {
    func testNonAppleProviderDoesNotRequestAppleSpeechPermission() {
        let gate = DictationPermissionGate()
        gate.micStatus = { .authorized }
        gate.speechStatus = { .denied }
        var speechRequested = 0
        gate.requestSpeech = { _ in speechRequested += 1 }
        gate.inputMonitoringGranted = { true }
        var requestMicCount = 0
        gate.requestMic = { _ in requestMicCount += 1 }

        var result: (Bool, String?)?
        gate.preflight(provider: "doubao") { granted, msg in result = (granted, msg) }

        XCTAssertEqual(result?.0, true)
        XCTAssertEqual(speechRequested, 0, "HIG Privacy: never request Speech for non-Apple providers")
        XCTAssertEqual(requestMicCount, 0, "Already-authorized mic must not re-prompt")
    }

    func testMicrophoneRequestedOnDemandWhenNotDetermined() {
        let gate = DictationPermissionGate()
        var currentStatus: AVAuthorizationStatus = .notDetermined
        gate.micStatus = { currentStatus }
        gate.inputMonitoringGranted = { true }
        var micHandler: ((Bool) -> Void)?
        gate.requestMic = { handler in micHandler = handler }
        gate.speechStatus = { .authorized }

        var result: Bool?
        gate.preflight(provider: "apple") { granted, _ in result = granted }

        XCTAssertNil(result, "Completion must wait for user answer in system prompt")
        currentStatus = .authorized
        micHandler?(true)
        XCTAssertEqual(result, true)
    }

    func testDeniedMicrophoneFailsWithGuidanceAndSkipsSpeech() {
        let gate = DictationPermissionGate()
        gate.micStatus = { .denied }
        gate.inputMonitoringGranted = { true }
        var speechChecked = 0
        gate.speechStatus = { speechChecked += 1; return .authorized }

        var result: (Bool, String?)?
        gate.preflight(provider: "apple") { granted, msg in result = (granted, msg) }

        XCTAssertEqual(result?.0, false)
        XCTAssertFalse((result?.1 ?? "").isEmpty)
        XCTAssertEqual(speechChecked, 0)
    }

    func testInputMonitoringRequestIsNonBlocking() {
        let gate = DictationPermissionGate()
        gate.micStatus = { .authorized }
        gate.speechStatus = { .authorized }
        gate.inputMonitoringGranted = { false }
        var inputRequests = 0
        gate.requestInputMonitoring = { inputRequests += 1 }

        var result: Bool?
        gate.preflight(provider: "apple") { granted, _ in result = granted }

        XCTAssertEqual(inputRequests, 1)
        XCTAssertEqual(result, true, "Denying Esc cancel must never block dictation")
    }

    // MARK: - Coordinator async preflight state machine

    private final class SpySpeech: SpeechSession {
        var startCount = 0
        func startRecording() throws { startCount += 1 }
        func stopRecording() {}
    }

    private final class SpyHUD: HUDControlling {
        var phases: [HUDState] = []
        var texts: [String] = []
        var lastPhase: HUDState? { phases.last }
        func show() {}
        func hide() {}
        func hide(after delay: TimeInterval) {}
        func setPhase(_ phase: HUDState) { phases.append(phase) }
        func setText(_ text: String) { texts.append(text) }
        func setLevels(_ levels: [Float]) {}
    }

    private final class SpyInjector: TextInjecting {
        func captureTarget() {}
        func pasteText(_ text: String, keepInClipboard: Bool, completion: ((InjectionOutcome) -> Void)?) {
            completion?(.pasted)
        }
    }

    private final class SpyHistory: HistoryStoring {
        func addEntry(originalText: String, refinedText: String?, audioFilename: String?) {}
    }

    private func makePendingCoordinator(
        speech: SpySpeech, hud: SpyHUD,
        preflight: @escaping (@escaping (Bool, String?) -> Void) -> Void
    ) -> RecordingCoordinator {
        RecordingCoordinator(
            speech: speech, hud: hud, injector: SpyInjector(), history: SpyHistory(),
            audio: RecordingAudioStore(start: { nil }, stop: { nil }),
            refinement: { text, completion in completion(.success(text)) },
            cleanupEnabled: { false }, vocabulary: { [] }, keepInClipboard: { false },
            antiMisclickDelay: { 0 }, permissionPreflight: preflight)
    }

    func testAsyncPermissionPendingDoesNotStartUntilGranted() {
        let speech = SpySpeech(), hud = SpyHUD()
        var pending: ((Bool, String?) -> Void)?
        let c = makePendingCoordinator(speech: speech, hud: hud, preflight: { pending = $0 })

        c.pressDown()
        XCTAssertEqual(c.state, .idle)
        XCTAssertEqual(speech.startCount, 0)

        pending?(true, nil)
        XCTAssertEqual(c.state, .recording)
        XCTAssertEqual(speech.startCount, 1)
    }

    func testReleaseBeforePermissionGrantCancelsStart() {
        let speech = SpySpeech(), hud = SpyHUD()
        var pending: ((Bool, String?) -> Void)?
        let c = makePendingCoordinator(speech: speech, hud: hud, preflight: { pending = $0 })

        c.pressDown()
        c.pressUp()  // user released hotkey before answering system prompt
        pending?(true, nil)

        XCTAssertEqual(c.state, .idle)
        XCTAssertEqual(speech.startCount, 0, "Must not start recording after key was released")
    }

    func testDeniedPermissionShowsNonBlockingHUDErrorWithoutModal() {
        let speech = SpySpeech(), hud = SpyHUD()
        var pending: ((Bool, String?) -> Void)?
        let c = makePendingCoordinator(speech: speech, hud: hud, preflight: { pending = $0 })

        c.pressDown()
        pending?(false, "请开启麦克风")

        XCTAssertEqual(c.state, .idle)
        XCTAssertEqual(hud.lastPhase, .error)
        XCTAssertEqual(hud.texts.last, "请开启麦克风")
        XCTAssertEqual(speech.startCount, 0)
    }
}
