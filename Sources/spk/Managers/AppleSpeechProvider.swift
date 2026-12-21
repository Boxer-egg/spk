import AVFoundation
import Foundation
import Speech

class AppleSpeechProvider: NSObject, SpeechRecognitionProvider, SFSpeechRecognizerDelegate {
    weak var delegate: SpeechRecognitionProviderDelegate?

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    // start/stop run on main, consumeAudioBuffer on the audio thread, and
    // resultHandler on a Speech framework queue. Keep all mutable state under
    // one lock and never call the delegate while holding it.
    private let stateLock = NSLock()
    private var _isStoppingIntentionally = false
    private var accumulator = SpeechSegmentAccumulator()

    var isStoppingIntentionally: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _isStoppingIntentionally
        }
        set {
            stateLock.lock()
            _isStoppingIntentionally = newValue
            stateLock.unlock()
        }
    }

    func start(audioEngine: AVAudioEngine) throws {
        let language = SettingsManager.shared.selectedLanguage
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.rawValue)),
            recognizer.isAvailable
        else {
            throw AppleSpeechError.recognizerNotAvailable
        }

        Diag.log(
            "apple start locale=\(language.rawValue) auth=\(SFSpeechRecognizer.authorizationStatus().rawValue) available=\(recognizer.isAvailable)"
        )

        stateLock.lock()
        accumulator.reset()
        _isStoppingIntentionally = false
        speechRecognizer = recognizer
        recognizer.delegate = self
        beginRequestLocked()
        stateLock.unlock()
    }

    /// Must be called with `stateLock` held.
    private func beginRequestLocked() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Never fall back to Apple's servers when on-device recognition is
        // unavailable for the selected locale.
        request.requiresOnDeviceRecognition = true

        recognitionRequest = request
        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            self?.handleResult(result, error: error, for: request)
        }
    }

    private func handleResult(
        _ result: SFSpeechRecognitionResult?, error: Error?,
        for request: SFSpeechAudioBufferRecognitionRequest
    ) {
        stateLock.lock()
        // A cancelled task from a previous utterance (or take) can still deliver
        // a trailing callback; ignore anything not belonging to the live request.
        guard request === recognitionRequest else {
            stateLock.unlock()
            return
        }

        if let result {
            if result.isFinal {
                accumulator.commit(result.bestTranscription.formattedString)

                if _isStoppingIntentionally {
                    let finalText = accumulator.combined
                    stateLock.unlock()
                    Diag.log("apple final chars=\(finalText.count)")
                    notifyFinish(finalText)
                    cleanup()
                    return
                }

                // Mid-recording pause: `SFSpeechRecognizer` ends the task at
                // every utterance boundary. Keep the microphone running and
                // immediately attach a fresh task so the next sentence continues
                // the same dictation instead of being dropped.
                beginRequestLocked()
                let partialText = accumulator.combined
                stateLock.unlock()
                Diag.log("apple segment boundary chars=\(partialText.count)")
                notifyUpdate(partialText)
            } else {
                accumulator.partial = result.bestTranscription.formattedString
                let partialText = accumulator.combined
                stateLock.unlock()
                notifyUpdate(partialText)
            }
            return
        }

        if let error {
            Diag.log("apple error=\(error.localizedDescription)")
            let stopping = _isStoppingIntentionally
            // Silence timeouts ("No speech detected") either mean the user
            // stopped right after a pause or hasn't spoken yet. Keep whatever
            // was already recognized rather than wiping it with "".
            let noSpeech = (error as NSError).code == 1110

            if stopping {
                let finalText = accumulator.combined
                stateLock.unlock()
                notifyFinish(finalText)
                cleanup()
            } else if noSpeech {
                beginRequestLocked()
                let partialText = accumulator.combined
                stateLock.unlock()
                notifyUpdate(partialText)
            } else {
                stateLock.unlock()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.delegate?.provider(self, didFailWithError: error)
                }
                cleanup()
            }
        }
    }

    private func notifyUpdate(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.provider(self, didUpdateText: text)
        }
    }

    private func notifyFinish(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.provider(self, didFinishWithText: text)
        }
    }

    func consumeAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        stateLock.lock()
        let request = recognitionRequest
        stateLock.unlock()
        request?.append(buffer)
    }

    func stop() {
        stateLock.lock()
        _isStoppingIntentionally = true
        let request = recognitionRequest
        stateLock.unlock()
        // Signal the end of audio so the active task flushes its final segment.
        request?.endAudio()
    }

    // Internal for testability
    func cleanup() {
        stateLock.lock()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        _isStoppingIntentionally = false
        stateLock.unlock()
    }

    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {}
}

enum AppleSpeechError: Error, LocalizedError {
    case unableToCreateRequest
    case recognizerNotAvailable

    var errorDescription: String? {
        switch self {
        case .unableToCreateRequest:
            return "Unable to create speech recognition request."
        case .recognizerNotAvailable:
            return "Speech recognizer is not available for the selected language."
        }
    }
}
