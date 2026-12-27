import AVFoundation
import CoreGraphics
import Foundation
import Speech

/// Apple HIG Privacy: request access only when the user shows intent (starts
/// dictating) and only for data actually needed by the chosen provider.
/// - Microphone: required for every dictation.
/// - Apple Speech authorization: only needed when provider is Apple Speech.
/// - Input Monitoring: only used for Esc-to-cancel during dictation, so it is
///   requested non-blockingly and never prevents dictation from starting.
final class DictationPermissionGate {
    var micStatus: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
    var requestMic: (@escaping (Bool) -> Void) -> Void = { handler in
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: handler)
    }
    var speechStatus: () -> SFSpeechRecognizerAuthorizationStatus = { SFSpeechRecognizer.authorizationStatus() }
    var requestSpeech: (@escaping (SFSpeechRecognizerAuthorizationStatus) -> Void) -> Void = { handler in
        SFSpeechRecognizer.requestAuthorization(handler)
    }
    var inputMonitoringGranted: () -> Bool = { CGPreflightListenEventAccess() }
    var requestInputMonitoring: () -> Void = { _ = CGRequestListenEventAccess() }

    init() {}

    func preflight(provider: String, completion: @escaping (Bool, String?) -> Void) {
        // Optional capability (Esc cancel): never blocks recording.
        if !inputMonitoringGranted() {
            requestInputMonitoring()
            Diag.log("permission: requested Input Monitoring on dictation (non-blocking)")
        }

        switch micStatus() {
        case .authorized:
            checkSpeechIfNeeded(provider: provider, completion: completion)
        case .notDetermined:
            Diag.log("permission: requesting Microphone on dictation")
            requestMic { [weak self] granted in
                self?.onMain {
                    if granted {
                        self?.checkSpeechIfNeeded(provider: provider, completion: completion)
                    } else {
                        completion(false, localized("perm.mic.deniedShort"))
                    }
                }
            }
        case .denied, .restricted:
            completion(false, localized("perm.mic.deniedShort"))
        @unknown default:
            completion(false, localized("perm.mic.deniedShort"))
        }
    }

    private func checkSpeechIfNeeded(
        provider: String, completion: @escaping (Bool, String?) -> Void
    ) {
        guard provider == "apple" else {
            completion(true, nil)
            return
        }
        switch speechStatus() {
        case .authorized:
            completion(true, nil)
        case .notDetermined:
            Diag.log("permission: requesting Speech Recognition on Apple dictation")
            requestSpeech { [weak self] status in
                self?.onMain {
                    if status == .authorized {
                        completion(true, nil)
                    } else {
                        completion(false, localized("perm.speech.deniedShort"))
                    }
                }
            }
        case .denied, .restricted:
            completion(false, localized("perm.speech.deniedShort"))
        @unknown default:
            completion(false, localized("perm.speech.deniedShort"))
        }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
