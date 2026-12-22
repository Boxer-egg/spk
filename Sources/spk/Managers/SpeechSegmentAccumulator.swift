import Foundation

/// Joins the utterances of one dictation into a single transcript.
///
/// On-device `SFSpeechRecognizer` does not reliably emit `isFinal` on a pause.
/// Instead, when a pause ends it may place the finished utterance on the
/// timeline (`segments.first.timestamp > 0`, possibly revising its text) and
/// then reset `bestTranscription` to the next utterance
/// (`segments.first.timestamp == 0`, `segments.count` back to 1), overwriting
/// earlier speech. Sometimes it resets before the previous utterance ever gets
/// a timeline anchor, so we also take an audio-derived pause duration as a
/// second signal.
struct SpeechSegmentAccumulator {
    enum Outcome: Equatable {
        case updated
        /// A new utterance started; the previous one was committed first.
        case newUtterance
        /// A late placement callback for an already committed utterance.
        case ignoredStale
    }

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

    /// Feeds a partial result.
    ///
    /// - Parameters:
    ///   - segmentCount: number of `SFTranscriptionSegment`s in this result
    ///   - timelineStart: `segments.first.timestamp` (0 while the utterance is
    ///     still being revised, > 0 once placed on the timeline)
    ///   - pauseBefore: audio-derived pause (seconds) heard before this result's
    ///     speech started
    @discardableResult
    mutating func updatePartial(
        _ text: String,
        segmentCount: Int,
        timelineStart: TimeInterval,
        pauseBefore: TimeInterval = 0
    ) -> Outcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .updated }

        // Late placement of an utterance we already committed: never let it
        // overwrite the utterance currently being built.
        if timelineStart > 0, !partial.isEmpty, trimmed != partial,
            committed.last == trimmed
        {
            return .ignoredStale
        }

        // If the new text contains the whole previous partial (prefix, suffix,
        // or in the middle — e.g. "234" -> "1234"), treating it as an in-place
        // revision cannot lose any recognized words, so do not split.
        let extendsPrevious =
            !partial.isEmpty
            && (trimmed.hasPrefix(partial) || partial.hasPrefix(trimmed)
                || trimmed.contains(partial) || partial.contains(trimmed))

        if startsNewUtterance(
            trimmed, segmentCount: segmentCount, timelineStart: timelineStart,
            pauseBefore: pauseBefore, extendsPrevious: extendsPrevious)
        {
            committed.append(partial)
            partial = trimmed
            partialSegmentCount = segmentCount
            partialTimelineStart = timelineStart
            return .newUtterance
        }

        partial = trimmed
        partialSegmentCount = segmentCount
        partialTimelineStart = timelineStart
        return .updated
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
        _ text: String, segmentCount: Int, timelineStart: TimeInterval,
        pauseBefore: TimeInterval, extendsPrevious: Bool
    ) -> Bool {
        guard !partial.isEmpty, !extendsPrevious else { return false }

        if timelineStart > 0 {
            // A placed result normally anchors the utterance it belongs to.
            // Only treat it as new if the previous partial was already placed at
            // an earlier anchor on the timeline.
            return partialTimelineStart > 0 && timelineStart > partialTimelineStart + 0.2
        }

        // The previous utterance was already placed on the timeline and the
        // recognizer moved on to an unplaced utterance.
        if partialTimelineStart > 0 { return true }

        // Segment list restarted (e.g. 3 -> 1).
        if partialSegmentCount > 0, segmentCount < partialSegmentCount { return true }

        // Audio says there was a real pause before this speech started, even if
        // the recognizer never placed the previous utterance.
        if pauseBefore >= SpeechActivityTracker.pauseThreshold { return true }

        // No pause and no reset signal: this is an in-place revision such as
        // "234" -> "1234" or "今天天" -> "今天天气".
        return false
    }
}
