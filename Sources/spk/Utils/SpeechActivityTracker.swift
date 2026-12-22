import Foundation

/// Tracks speech vs silence directly from the captured PCM stream. The on-device
/// recognizer does not always tell us when a pause ended, so this gives a
/// second, independent signal: a pause of >= `pauseThreshold` seconds followed
/// by new speech marks a likely utterance boundary.
struct SpeechActivityTracker {
    static let speechRMSThreshold: Float = 0.008
    static let pauseThreshold: TimeInterval = 0.9

    private(set) var audioTime: TimeInterval = 0
    private(set) var lastSpeechTime: TimeInterval = 0
    private(set) var isSpeaking = false
    private var hasSeenSpeech = false

    /// Longest silence seen immediately before the current speech run, reset
    /// once a recognition result has consumed it.
    private(set) var pendingPause: TimeInterval = 0

    mutating func ingest(sampleCount: Int, sampleRate: Double, rms: Float) {
        guard sampleCount > 0, sampleRate > 0 else { return }
        audioTime += Double(sampleCount) / sampleRate

        if rms >= Self.speechRMSThreshold {
            if !isSpeaking {
                let gap = audioTime - lastSpeechTime
                if hasSeenSpeech, gap >= Self.pauseThreshold {
                    pendingPause = max(pendingPause, gap)
                }
            }
            isSpeaking = true
            hasSeenSpeech = true
            lastSpeechTime = audioTime
        } else {
            isSpeaking = false
        }
    }

    mutating func consumePendingPause() -> TimeInterval {
        defer { pendingPause = 0 }
        return pendingPause
    }

    mutating func reset() {
        audioTime = 0
        lastSpeechTime = 0
        isSpeaking = false
        hasSeenSpeech = false
        pendingPause = 0
    }
}
