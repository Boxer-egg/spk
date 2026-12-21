import Foundation
import Speech
import AVFoundation

protocol SpeechManagerDelegate: AnyObject {
    func speechManager(_ manager: SpeechManager, didUpdateText text: String)
    func speechManager(_ manager: SpeechManager, didUpdateLevels levels: [Float])
    func speechManager(_ manager: SpeechManager, didFinishWithText text: String)
    func speechManager(_ manager: SpeechManager, didFailWithError error: Error)
}

class SpeechManager: NSObject {
    weak var delegate: SpeechManagerDelegate?

    private var currentProvider: SpeechRecognitionProvider?
    private var audioEngine = AVAudioEngine()
    private let relay = AudioBufferRelay()
    private var spectrum = AudioSpectrum(sampleRate: 48_000)
    private var tapBuffers = 0

    private var currentLanguage: Language = .zhCN

    func setLanguage(_ language: Language) {
        self.currentLanguage = language
    }

    /// Pre-warms the audio engine so the first recording starts faster.
    /// Call this after app launch or when the input device changes.
    func prewarm() {
        rebuildEngine()
        AudioDeviceManager.shared.bindEngine(audioEngine, toDeviceUID: SettingsManager.shared.selectedInputDeviceUID)
        _ = audioEngine.inputNode
        audioEngine.prepare()
    }

    func startRecording() throws {
        relay.reset()

        if currentProvider != nil {
            currentProvider?.stop()
            currentProvider = nil
        }

        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        rebuildEngine()
        AudioDeviceManager.shared.bindEngine(audioEngine, toDeviceUID: SettingsManager.shared.selectedInputDeviceUID)

        let provider: SpeechRecognitionProvider
        switch SettingsManager.shared.selectedSpeechProvider {
        case "doubao":
            provider = DoubaoProvider()
        case "tongyi":
            provider = TongyiProvider()
        case "whisper":
            provider = WhisperProvider()
        case "whisperkit":
            provider = WhisperKitProvider()
        default:
            provider = AppleSpeechProvider()
        }
        provider.delegate = self
        currentProvider = provider

        // Whisper needs an audio file for upload
        if SettingsManager.shared.selectedSpeechProvider == "whisper" {
            _ = AudioRecorderManager.shared.startRecording(identifier: "whisper")
        }

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.inputFormat(forBus: 0)
        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            throw SpeechManagerError.noInputAvailable
        }

        installInputTap(on: inputNode, format: recordingFormat)

        audioEngine.prepare()
        do {
            try startEngineWithTimeout()
        } catch {
            relay.reset()
            audioEngine.inputNode.removeTap(onBus: 0)
            rebuildEngine()
            AudioDeviceManager.shared.bindEngine(audioEngine, toDeviceUID: SettingsManager.shared.selectedInputDeviceUID)
            let fallbackNode = audioEngine.inputNode
            let fallbackFormat = fallbackNode.inputFormat(forBus: 0)
            guard fallbackFormat.sampleRate > 0, fallbackFormat.channelCount > 0 else {
                throw SpeechManagerError.noInputAvailable
            }
            installInputTap(on: fallbackNode, format: fallbackFormat)
            audioEngine.prepare()
            try startEngineWithTimeout()
        }

        try provider.start(audioEngine: audioEngine)

        // Flush whatever was captured while the provider was still attaching.
        relay.attach { [weak self] buffer in
            self?.currentProvider?.consumeAudioBuffer(buffer)
        }
        Diag.log("speech attach provider=\(type(of: provider)) tapBuffers=\(tapBuffers)")
    }

    func stopRecording() {
        Diag.log("speech stop tapBuffers=\(tapBuffers)")
        currentProvider?.stop()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        // Nothing can consume buffers now; drop them and detach the sink.
        relay.reset()
    }

    /// Rebuilds the audio engine so inputNode picks up the new device's format.
    /// Call this after changing the microphone selection.
    private func rebuildEngine() {
        audioEngine.stop()
        audioEngine = AVAudioEngine()
    }

    private func installInputTap(on inputNode: AVAudioInputNode, format: AVAudioFormat) {
        spectrum = AudioSpectrum(sampleRate: format.sampleRate)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.updateLevels(from: buffer)
            self.tapBuffers += 1
            self.relay.receive(buffer)
        }
    }

    /// Starts the audio engine on a background thread with a timeout.
    /// Prevents indefinite main-thread hang when CoreAudio's HAL proxy
    /// blocks after a device route change (see koe missuo/koe#77).
    private func startEngineWithTimeout(timeout: TimeInterval = 3.0) throws {
        let engine = self.audioEngine
        let semaphore = DispatchSemaphore(value: 0)
        var startError: Error?

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try engine.start()
            } catch {
                startError = error
            }
            semaphore.signal()
        }

        let result = semaphore.wait(timeout: .now() + timeout)
        if result == .timedOut {
            DispatchQueue.global(qos: .default).async {
                engine.stop()
            }
            throw SpeechManagerError.engineStartTimeout
        }

        if let error = startError {
            throw error
        }
    }

    private func updateLevels(from buffer: AVAudioPCMBuffer) {
        guard let spectrum else { return }
        let levels = spectrum.analyze(buffer)
        DispatchQueue.main.async {
            self.delegate?.speechManager(self, didUpdateLevels: levels)
        }
    }
}

extension SpeechManager: SpeechRecognitionProviderDelegate {
    func provider(_ provider: SpeechRecognitionProvider, didUpdateText text: String) {
        guard provider === currentProvider else { return }
        delegate?.speechManager(self, didUpdateText: text)
    }

    func provider(_ provider: SpeechRecognitionProvider, didFinishWithText text: String) {
        guard provider === currentProvider else { return }
        delegate?.speechManager(self, didFinishWithText: text)
        currentProvider = nil
    }

    func provider(_ provider: SpeechRecognitionProvider, didFailWithError error: Error) {
        guard provider === currentProvider else { return }
        delegate?.speechManager(self, didFailWithError: error)
        currentProvider = nil
    }
}

enum SpeechManagerError: Error, LocalizedError {
    case noInputAvailable
    case engineStartTimeout

    var errorDescription: String? {
        switch self {
        case .noInputAvailable:
            return "No audio input device available."
        case .engineStartTimeout:
            return "Audio engine start timed out. The input device may be busy or disconnected."
        }
    }
}
