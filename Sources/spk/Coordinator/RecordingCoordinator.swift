import Foundation

protocol SpeechSession: AnyObject {
    func startRecording() throws
    func stopRecording()
}

extension SpeechManager: SpeechSession {}

protocol HUDControlling: AnyObject {
    func show()
    func hide()
    func hide(after delay: TimeInterval)
    func setPhase(_ phase: HUDState)
    func setText(_ text: String)
    func setLevels(_ levels: [Float])
}

protocol TextInjecting: AnyObject {
    func captureTarget()
    func pasteText(
        _ text: String, keepInClipboard: Bool, completion: ((InjectionOutcome) -> Void)?)
}

extension ClipboardManager: TextInjecting {}

protocol HistoryStoring: AnyObject {
    func addEntry(originalText: String, refinedText: String?, audioFilename: String?)
}

extension HistoryManager: HistoryStoring {}

/// The history audio recorder, as two closures so the coordinator can be tested
/// without touching the filesystem.
struct RecordingAudioStore {
    var start: () -> URL?
    var stop: () -> URL?
}

/// Owns the dictation flow: shortcut press → capture → transcribe → clean up →
/// insert. All system dependencies are injected so the state machine can be
/// unit-tested without a microphone, a panel or the pasteboard.
final class RecordingCoordinator {
    enum State: Equatable {
        case idle, recording, transcribing, inserting
    }

    private(set) var state: State = .idle {
        didSet {
            if state != oldValue { onStateChanged?(state) }
        }
    }

    /// Lets the menu bar reflect what the app is doing (recording / refining).
    var onStateChanged: ((State) -> Void)?

    /// A stray Escape (dismissing a menu, say) must not destroy a dictation, so
    /// the first press arms the cancel and a second press inside this window
    /// discards it.
    private static let cancelArmWindow: TimeInterval = 2.5

    private let speech: SpeechSession
    private let hud: HUDControlling
    private let injector: TextInjecting
    private let history: HistoryStoring
    private let audio: RecordingAudioStore
    private let refinement: (String, @escaping (Result<String, Error>) -> Void) -> Void
    private let cleanupEnabled: () -> Bool
    private let vocabulary: () -> [String]
    private let rules: () -> [ReplacementRule]
    private let keepInClipboard: () -> Bool
    private let antiMisclickDelay: () -> TimeInterval
    private let onTranscriptCommitted: (String) -> Void
    private let onTextPasted: (String) -> Void
    private let permissionPreflight: (@escaping (Bool, String?) -> Void) -> Void
    private var preflightToken = 0
    private var awaitingPermission = false
    private var discardAfterPermission = false

    private var hudShown = false
    private var showWorkItem: DispatchWorkItem?
    private var cancelArmed = false
    private var cancelArmWorkItem: DispatchWorkItem?
    private var audioURL: URL?

    init(
        speech: SpeechSession,
        hud: HUDControlling,
        injector: TextInjecting,
        history: HistoryStoring,
        audio: RecordingAudioStore,
        refinement: @escaping (String, @escaping (Result<String, Error>) -> Void) -> Void,
        cleanupEnabled: @escaping () -> Bool,
        vocabulary: @escaping () -> [String],
        keepInClipboard: @escaping () -> Bool,
        antiMisclickDelay: @escaping () -> TimeInterval,
        onTranscriptCommitted: @escaping (String) -> Void = { _ in },
        rules: @escaping () -> [ReplacementRule] = { [] },
        onTextPasted: @escaping (String) -> Void = { _ in },
        permissionPreflight: @escaping (@escaping (Bool, String?) -> Void) -> Void = { $0(true, nil) }
    ) {
        self.speech = speech
        self.hud = hud
        self.injector = injector
        self.history = history
        self.audio = audio
        self.refinement = refinement
        self.cleanupEnabled = cleanupEnabled
        self.vocabulary = vocabulary
        self.rules = rules
        self.keepInClipboard = keepInClipboard
        self.antiMisclickDelay = antiMisclickDelay
        self.onTranscriptCommitted = onTranscriptCommitted
        self.onTextPasted = onTextPasted
        self.permissionPreflight = permissionPreflight
    }

    // MARK: - Shortcut events

    func pressDown() {
        guard state == .idle else { return }
        begin()
    }

    func pressUp() {
        if awaitingPermission {
            // Released trigger before permission resolved: cancel pending start.
            discardAfterPermission = true
            return
        }
        guard state == .recording else { return }
        // Released before the HUD appeared: a stray tap, not a dictation.
        if !hudShown {
            discard()
            return
        }
        finish()
    }

    func toggle() {
        switch state {
        case .idle:
            begin()
        case .recording:
            hudShown ? finish() : discard()
        case .transcribing, .inserting:
            break
        }
    }

    func handleEscape() {
        if awaitingPermission {
            preflightToken += 1
            awaitingPermission = false
            discardAfterPermission = false
            Diag.log("coordinator escape cancelled permission preflight")
            return
        }
        Diag.log("coordinator escape state=\(state) hudShown=\(hudShown) armed=\(cancelArmed)")
        guard state == .recording, hudShown else { return }

        if cancelArmed {
            cancel()
            return
        }

        cancelArmed = true
        hud.setPhase(.confirmCancel)

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.cancelArmed else { return }
            self.cancelArmed = false
            if self.state == .recording { self.hud.setPhase(.listening) }
        }
        cancelArmWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.cancelArmWindow, execute: workItem)
    }

    // MARK: - Speech callbacks

    func handlePartial(_ text: String) {
        guard state == .recording else { return }
        hud.setText(text)
    }

    func handleLevels(_ levels: [Float]) {
        guard state == .recording else { return }
        hud.setLevels(levels)
    }

    func handleFinal(_ raw: String) {
        // The recognizer can finish on its own after a long silence; treat that
        // as the end of the take instead of dropping the transcript.
        if state == .recording {
            finish()
        }
        // Anything that arrives after a cancel or a discard is noise.
        guard state == .transcribing else { return }

        Diag.log("coordinator final raw=\(raw.count) chars")
        let cleaned = TranscriptCleanup.apply(
            raw, cleanupEnabled: cleanupEnabled(), vocabulary: vocabulary(), rules: rules())

        guard !cleaned.isEmpty else {
            endWithoutInserting()
            return
        }

        state = .inserting
        hud.setPhase(.refining)
        hud.setText(cleaned)

        refinement(cleaned) { [weak self] result in
            // The refinement pipeline (network + skills) can call back on any
            // thread; UI work below has to happen on the main one.
            self?.onMain {
                guard let self else { return }
                switch result {
                case .success(let final):
                    self.deliver(final, original: raw)
                case .failure(let error):
                    NSLog("Spk: refinement failed: \(error.localizedDescription)")
                    self.deliver(cleaned, original: raw, refinementFailed: true)
                }
            }
        }
    }

    func handleError(_ error: Error) {
        Diag.log("coordinator error: \(error.localizedDescription)")
        guard state == .recording || state == .transcribing else { return }
        NSLog("Spk: speech error: \(error.localizedDescription)")

        showWorkItem?.cancel()
        showWorkItem = nil
        hud.setPhase(.error)
        hud.setText(error.localizedDescription)
        hud.hide(after: 1.5)

        discardAudio()
        state = .idle
    }

    // MARK: - Flow

    private func begin() {
        Diag.log("coordinator begin")
        guard !awaitingPermission else { return }
        preflightToken += 1
        let token = preflightToken
        awaitingPermission = true
        discardAfterPermission = false

        permissionPreflight { [weak self] granted, reason in
            let work = { [weak self] in
                guard let self, self.preflightToken == token, self.awaitingPermission else { return }
                self.awaitingPermission = false
                if !granted || self.discardAfterPermission {
                    let userReleasedEarly = self.discardAfterPermission
                    self.discardAfterPermission = false
                    if !granted && !userReleasedEarly {
                        self.presentStartFailure(reason ?? localized("perm.mic.deniedShort"))
                    }
                    self.state = .idle
                    return
                }
                self.startRecordingSession()
            }
            if Thread.isMainThread {
                work()
            } else {
                DispatchQueue.main.async(execute: work)
            }
        }
    }

    private func startRecordingSession() {
        Diag.log("coordinator start session (permissions ok)")
        state = .recording
        hudShown = false
        cancelArmed = false
        injector.captureTarget()

        audioURL = audio.start()

        do {
            try speech.startRecording()
        } catch {
            Diag.log("coordinator start failed: \(error.localizedDescription)")
            NSLog("Spk: failed to start recording: \(error.localizedDescription)")
            presentStartFailure(error.localizedDescription)
            return
        }

        scheduleHUDShow()
    }

    private func presentStartFailure(_ message: String) {
        discardAudio()
        // Show non-blocking HUD feedback instead of a modal alert mid-workflow.
        hud.show()
        hud.setPhase(.error)
        hud.setText(message)
        hud.hide(after: 3.5)
        state = .idle
    }

    private func scheduleHUDShow() {
        showWorkItem?.cancel()

        let delay = antiMisclickDelay()
        guard delay > 0 else {
            showHUD()
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.state == .recording else { return }
            self.showHUD()
        }
        showWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func showHUD() {
        hudShown = true
        hud.setPhase(.listening)
        hud.show()
    }

    private func finish() {
        Diag.log("coordinator finish")
        disarmCancel()
        state = .transcribing
        cancelHUDShow()
        hud.setPhase(.processing)
        _ = audio.stop()
        speech.stopRecording()
    }

    /// Stray tap: stop everything and throw the take away.
    private func discard() {
        cancelHUDShow()
        disarmCancel()
        state = .idle
        speech.stopRecording()
        discardAudio()
        hud.hide()
    }

    /// Escape twice: drop the take without inserting anything.
    func cancel() {
        guard state == .recording else { return }
        cancelHUDShow()
        disarmCancel()
        state = .idle
        speech.stopRecording()
        discardAudio()
        hud.hide()
    }

    private func endWithoutInserting() {
        hud.hide()
        discardAudio()
        state = .idle
    }

    private func deliver(_ text: String, original: String, refinementFailed: Bool = false) {
        let keep = keepInClipboard()
        injector.pasteText(text, keepInClipboard: keep) { [weak self] outcome in
            guard let self else { return }

            switch outcome {
            case .pasted:
                self.onTextPasted(text)
                self.hud.setPhase(refinementFailed ? .error : .success)
                self.hud.setText(
                    refinementFailed ? localized("hud.refineFailed") : text)
            case .leftOnClipboard:
                self.hud.setPhase(.error)
                self.hud.setText(localized("hud.pasteBlockedAccessibility"))
            case .blockedBySecureInput:
                self.hud.setPhase(.error)
                self.hud.setText(localized("hud.pasteBlockedSecureInput"))
            }

            self.history.addEntry(
                originalText: original,
                refinedText: text != original ? text : nil,
                audioFilename: self.audioURL?.lastPathComponent)
            self.onTranscriptCommitted(text)
            self.audioURL = nil

            self.hud.hide(after: 1.2)
            self.state = .idle
        }
    }

    private func cancelHUDShow() {        showWorkItem?.cancel()
        showWorkItem = nil
    }

    private func disarmCancel() {
        cancelArmWorkItem?.cancel()
        cancelArmWorkItem = nil
        cancelArmed = false
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func discardAudio() {
        _ = audio.stop()
        if let url = audioURL {
            try? FileManager.default.removeItem(at: url)
        }
        audioURL = nil
    }
}
