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
    private var activity = SpeechActivityTracker()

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
        accumulator.usesFullWidthPunctuation = language.usesFullWidthPunctuation
        activity.reset()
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
        let contextTerms = Array(DictionaryStore.shared.activeTerms.prefix(100))
        if !contextTerms.isEmpty {
            request.contextualStrings = contextTerms
        }
        // Never fall back to Apple's servers when on-device recognition is
        // unavailable for the selected locale.
        request.requiresOnDeviceRecognition = true
        // Ask the recognizer for commas/periods/question marks itself; without
        // this the transcript is delivered as a single unpunctuated run of text.
        request.addsPunctuation = true
        request.taskHint = .dictation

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
            let transcription = result.bestTranscription
            let timelineStart = transcription.segments.first?.timestamp ?? 0

            if result.isFinal {
                if _isStoppingIntentionally {
                    accumulator.finish(transcription.formattedString)
                    let finalText = accumulator.finalizedText
                    stateLock.unlock()
                    Diag.log("apple final chars=\(finalText.count)")
                    notifyFinish(finalText)
                    cleanup()
                    return
                }

                // Some OS builds finalize a request on a long pause rather than
                // resetting it. Commit this utterance and keep listening with a
                // fresh task instead of ending the dictation.
                accumulator.finish(transcription.formattedString)
                beginRequestLocked()
                let partialText = accumulator.combined
                stateLock.unlock()
                Diag.log("apple mid-recording isFinal committed chars=\(partialText.count)")
                notifyUpdate(partialText)
                return
            }

            // On-device recognition can reset `bestTranscription` to the next
            // utterance after a pause without ever sending isFinal. Commit the
            // finished utterance before it is overwritten, using both the
            // recognizer's timeline metadata and our own audio-derived pause.
            let previousPartial = accumulator.partial
            let resultSegmentCount = transcription.segments.count
            let pauseBefore = activity.consumePendingPause()
            let outcome = accumulator.updatePartial(
                transcription.formattedString,
                segmentCount: transcription.segments.count,
                timelineStart: timelineStart,
                pauseBefore: pauseBefore
            )
            let partialText = accumulator.combined
            stateLock.unlock()
            if outcome == .newUtterance {
                Diag.log(
                    "apple utterance boundary total chars=\(partialText.count) pause=\(String(format: "%.1f", pauseBefore)) segs=\(resultSegmentCount)"
                )
            } else if outcome == .updated, !previousPartial.isEmpty,
                !transcription.formattedString.hasPrefix(previousPartial),
                !previousPartial.hasPrefix(transcription.formattedString)
            {
                // Diagnostic: the text diverged but was not treated as a new
                // utterance. If a half sentence ever goes missing, this line
                // shows exactly what the recognizer reported.
                Diag.log(
                    "apple partial revision prev=\(previousPartial.count) new=\(transcription.formattedString.count) segs=\(transcription.segments.count) ts=\(String(format: "%.2f", timelineStart)) pause=\(String(format: "%.1f", pauseBefore))"
                )
            }
            notifyUpdate(partialText)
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
                accumulator.commitPartial()
                let finalText = accumulator.finalizedText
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
        let frameCount = Int(buffer.frameLength)
        var rms: Float = 0
        if frameCount > 0, let channel = buffer.floatChannelData?[0] {
            var sumSquares: Float = 0
            for i in 0..<frameCount {
                let sample = channel[i]
                sumSquares += sample * sample
            }
            rms = sqrt(sumSquares / Float(frameCount))
        }
        let sampleRate = buffer.format.sampleRate > 0 ? buffer.format.sampleRate : 48_000

        stateLock.lock()
        activity.ingest(sampleCount: frameCount, sampleRate: sampleRate, rms: rms)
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
