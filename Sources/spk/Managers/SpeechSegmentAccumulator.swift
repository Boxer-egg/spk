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

    /// Set from the selected dictation language: CJK languages use `，`/`。`,
    /// English uses `, `/`.` .
    var usesFullWidthPunctuation = true

    /// Live transcript. Pause-separated utterances are joined with a comma so
    /// the result reads like the system Dictation instead of running the
    /// clauses together with a space.
    var combined: String {
        var result = ""
        for segment in committed + [partial] {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if result.isEmpty {
                result = trimmed
                continue
            }
            if !Self.endsWithPunctuation(result) {
                result += usesFullWidthPunctuation ? "，" : ", "
            } else if !usesFullWidthPunctuation {
                result += " "
            }
            result += trimmed
        }
        return result
    }

    /// The finished transcript with a sentence-ending mark (。 or .) when the
    /// recognizer did not supply one.
    var finalizedText: String {
        let text = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return text }
        if Self.endsWithTerminalPunctuation(text) { return text }
        return text + (usesFullWidthPunctuation ? "。" : ".")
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

        // Only treat this as an in-place revision when the NEW text still
        // contains the whole previous partial (e.g. "234" -> "1234"): nothing
        // can be lost. The reverse (previous text contains the shorter new
        // text) is NOT an extension: after a pause the next utterance's first
        // character ("在") may appear somewhere inside the previous sentence
        // ("...好的5秒到了" / "在5秒之后试试") and would otherwise overwrite it.
        let extendsPrevious =
            !partial.isEmpty
            && (trimmed.hasPrefix(partial) || trimmed.contains(partial))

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

        // Placement of the active utterance can occasionally come back shorter
        // than the last partial (e.g. "5秒之后" -> "之后"). Keep the fuller
        // draft instead of dropping already-recognized words.
        let placedShrink =
            timelineStart > 0 && partialTimelineStart == 0 && partial.count > trimmed.count
            && (partial.contains(trimmed) || partial.hasPrefix(trimmed))
        partial = placedShrink ? partial : trimmed
        partialSegmentCount = segmentCount
        partialTimelineStart = timelineStart
        return .updated
    }

    /// Feeds the final result delivered after `endAudio()`.
    ///
    /// The final callback can occasionally be shorter than the last partial
    /// (e.g. partial "之后试试" then final "之后"). Never replace a longer
    /// partial with a shorter final that merely prefixes it.
    mutating func finish(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            commit(partial)
            return
        }
        if partial.isEmpty {
            commit(trimmed)
            return
        }
        if trimmed.hasPrefix(partial) || trimmed.contains(partial) {
            commit(trimmed)
        } else if partial.hasPrefix(trimmed) || partial.contains(trimmed) {
            commit(partial)
        } else {
            commit(trimmed.count >= partial.count ? trimmed : partial)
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

        // Segment list restarted (e.g. 3 -> 1). The recognizer commonly lowers
        // the segment count by one or two as it revises punctuation/wording of
        // the SAME utterance (captured: 23 -> 22, no pause, same sentence).
        // Treating every decrease as a reset committed that partial and then
        // appended the revised full sentence again. Only a collapse all the
        // way back to a single fresh segment is a boundary signal.
        if partialSegmentCount > 1, segmentCount == 1 { return true }

        // Audio says there was a real pause before this speech started, even if
        // the recognizer never placed the previous utterance.
        if pauseBefore >= SpeechActivityTracker.pauseThreshold { return true }

        // No pause and no reset signal: this is an in-place revision such as
        // "234" -> "1234" or "今天天" -> "今天天气".
        return false
    }

    // MARK: - Punctuation helpers

    private static let punctuationCharacters: Set<Character> = [
        "。", "，", "！", "？", "；", "：", "、", ".", ",", "!", "?", ";", ":", "…",
    ]

    private static let terminalCharacters: Set<Character> = [
        "。", "！", "？", ".", "!", "?", "…",
    ]

    private static func endsWithPunctuation(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else {
            return false
        }
        return punctuationCharacters.contains(last)
    }

    private static func endsWithTerminalPunctuation(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = trimmed.last, "”’」』）)】》\"'".contains(last) {
            trimmed.removeLast()
        }
        guard let last = trimmed.last else { return false }
        return terminalCharacters.contains(last)
    }
}
