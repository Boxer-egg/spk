import Foundation

/// Joins the utterances of one dictation into a single transcript.
///
/// On-device `SFSpeechRecognizer` does NOT emit `isFinal` on a pause. Instead,
/// once a pause ends, it places the finished utterance on the timeline
/// (`segments.first.timestamp > 0`, possibly retroactively revising its text)
/// and then starts the next utterance with `segments.first.timestamp == 0` and
/// `segments.count` reset to 1 — overwriting `bestTranscription` with only the
/// new utterance. Tracking those transitions lets us commit each utterance
/// before it gets overwritten.
struct SpeechSegmentAccumulator {
    private(set) var committed: [String] = []
    private(set) var partial: String = ""

    private var partialSegmentCount = 0
    private var partialTimelineStart: TimeInterval = 0

    var combined: String {
        (committed + [partial])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Feeds a partial result. Returns `true` when a new utterance started
    /// (the previous utterance was committed).
    @discardableResult
    mutating func updatePartial(
        _ text: String, segmentCount: Int, timelineStart: TimeInterval
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if startsNewUtterance(trimmed, segmentCount: segmentCount, timelineStart: timelineStart) {
            committed.append(partial)
            partial = trimmed
            partialSegmentCount = segmentCount
            partialTimelineStart = timelineStart
            return true
        }

        partial = trimmed
        partialSegmentCount = segmentCount
        partialTimelineStart = timelineStart
        return false
    }

    /// Feeds the final result delivered after `endAudio()`.
    mutating func finish(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            commit(trimmed)
        }
    }

    /// Commits the live partial without a final callback (e.g. an error on stop).
    mutating func commitPartial() {
        commit(partial)
    }

    mutating func reset() {
        committed.removeAll()
        partial = ""
        partialSegmentCount = 0
        partialTimelineStart = 0
    }

    // MARK: - Private

    private mutating func commit(_ segment: String) {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            committed.append(trimmed)
        }
        partial = ""
        partialSegmentCount = 0
        partialTimelineStart = 0
    }

    private func startsNewUtterance(
        _ text: String, segmentCount: Int, timelineStart: TimeInterval
    ) -> Bool {
        guard !partial.isEmpty else { return false }

        // Same utterance still being revised: shares its prefix with the
        // previous partial (e.g. "123" -> "1234"), or the recognizer just
        // placed the active utterance on the timeline ("234" -> "1234").
        if text.hasPrefix(partial) || partial.hasPrefix(text) {
            return false
        }
        if timelineStart > 0 {
            return false
        }
        let sharedPrefix = zip(text, partial).prefix { $0 == $1 }.count
        if sharedPrefix >= 2 {
            return false
        }

        // Previous utterance was placed on the timeline and the recognizer
        // moved on to a fresh utterance, or the segment list restarted.
        let leftPlacedUtterance = partialTimelineStart > 0
        let segmentListRestarted = partialSegmentCount >= 2 && segmentCount < partialSegmentCount
        return leftPlacedUtterance || segmentListRestarted
    }
}
