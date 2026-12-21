import Foundation

/// Joins the finalized utterances of one dictation with the live partial
/// transcript of the current utterance. On-device `SFSpeechRecognizer` ends
/// its recognition task at every pause (~2 s of silence); without this,
/// everything said before a pause was thrown away when the next utterance
/// started.
struct SpeechSegmentAccumulator {
    private(set) var committed: [String] = []
    var partial: String = ""

    var combined: String {
        (committed + [partial])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    mutating func commit(_ segment: String) {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            committed.append(trimmed)
        }
        partial = ""
    }

    mutating func reset() {
        committed.removeAll()
        partial = ""
    }
}
