import Foundation

/// The deterministic clean-up pass that runs on every transcript before any
/// model-based refinement: filler removal, then the user's own vocabulary.
enum TranscriptCleanup {
    static func apply(
        _ text: String, cleanupEnabled: Bool, vocabulary: [String],
        rules: [ReplacementRule] = []
    ) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanupEnabled {
            out = FillerRemoval.strip(out)
        }
        if !rules.isEmpty {
            out = ReplacementEngine.apply(in: out, rules: rules)
        }
        if !vocabulary.isEmpty {
            out = DictionaryCorrection.correctFirstLetterMisses(in: out, terms: vocabulary)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
