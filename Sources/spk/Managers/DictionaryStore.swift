import Foundation

enum DictionarySource: String, Codable {
    case manual
    case autoLearn
    case importFile
}

struct VocabularyTerm: Codable, Identifiable, Equatable {
    let id: UUID
    var term: String
    var isEnabled: Bool
    var source: DictionarySource
    let createdAt: Date
}

struct ReplacementRule: Codable, Identifiable, Equatable {
    let id: UUID
    var sources: [String]
    var target: String
    var isEnabled: Bool
    var source: DictionarySource
    let createdAt: Date
    var updatedAt: Date
}

/// A reversible unit of work (one auto-learned addition, one manual add, or one
/// batch import). Stores enough snapshots to roll back only what it changed.
struct LearningEvent: Codable, Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    var summary: String
    var addedTermIDs: [UUID]
    var addedRuleIDs: [UUID]
    /// Full snapshots of rules before new source variants were merged in.
    var modifiedRulesBefore: [ReplacementRule]
    var isUndone: Bool
}

enum DictionaryStoreError: Error, Equatable, LocalizedError {
    case invalidInput
    case tooLong
    case duplicate
    case conflict(existingTarget: String)

    var errorDescription: String? {
        switch self {
        case .invalidInput: return "请输入有效内容"
        case .tooLong: return "内容过长（最多 60 个字符）"
        case .duplicate: return "该词条或规则已存在"
        case .conflict(let target): return "该错误写法已映射到「\(target)」，未覆盖"
        }
    }
}

final class DictionaryStore: ObservableObject {
    static let shared = DictionaryStore()

    static let maxFieldLength = 60
    static let maxEvents = 50

    @Published private(set) var terms: [VocabularyTerm] = []
    @Published private(set) var rules: [ReplacementRule] = []
    @Published private(set) var events: [LearningEvent] = []

    @Published var autoLearnEnabled: Bool {
        didSet { UserDefaults.standard.set(autoLearnEnabled, forKey: Self.autoLearnEnabledKey) }
    }
    @Published var autoLearnObservationSeconds: Int {
        didSet { UserDefaults.standard.set(autoLearnObservationSeconds, forKey: Self.observationSecondsKey) }
    }
    @Published var aiJudgeEnabled: Bool {
        didSet { UserDefaults.standard.set(aiJudgeEnabled, forKey: Self.aiJudgeEnabledKey) }
    }

    static let autoLearnEnabledKey = "dictionary.autoLearnEnabled"
    static let observationSecondsKey = "dictionary.observationSeconds"
    static let aiJudgeEnabledKey = "dictionary.aiJudgeEnabled"
    private static let didMigrateKey = "dictionary.migratedCustomVocabulary"

    private let lock = NSLock()
    private let fileURL: URL?
    private let defaults: UserDefaults

    private struct Snapshot: Codable {
        var terms: [VocabularyTerm]
        var rules: [ReplacementRule]
        var events: [LearningEvent]
    }

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileURL =
            fileURL
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/spk/dictionary.json")
        self.autoLearnEnabled = defaults.object(forKey: Self.autoLearnEnabledKey) as? Bool ?? true
        self.aiJudgeEnabled = defaults.object(forKey: Self.aiJudgeEnabledKey) as? Bool ?? true
        let savedSeconds = defaults.integer(forKey: Self.observationSecondsKey)
        self.autoLearnObservationSeconds = [30, 60, 120].contains(savedSeconds) ? savedSeconds : 60
        load()
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
            let snap = try? JSONDecoder().decode(Snapshot.self, from: data)
        else { return }
        lock.lock()
        terms = snap.terms
        rules = snap.rules
        events = snap.events
        lock.unlock()
    }

    private func persist() {
        lock.lock()
        let snap = Snapshot(terms: terms, rules: rules, events: events)
        lock.unlock()
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Thread-safe snapshots for ASR callbacks and background workers.
    var activeTerms: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(terms.filter { $0.isEnabled }.map(\.term).prefix(200))
    }

    var activeRules: [ReplacementRule] {
        lock.lock()
        defer { lock.unlock() }
        return rules.filter { $0.isEnabled }
    }

    /// One-time migration of the legacy comma-separated `customVocabulary`
    /// setting into structured vocabulary terms.
    func migrateLegacyVocabularyIfNeeded(_ legacy: [String]) {
        guard !defaults.bool(forKey: Self.didMigrateKey) else { return }
        defaults.set(true, forKey: Self.didMigrateKey)
        for raw in legacy {
            _ = try? addTerm(raw, source: .manual)
        }
    }

    static func sanitize(_ raw: String) -> String {
        let collapsed = raw.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let filtered = collapsed.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(filtered))
    }

    /// Parses a comma-separated list of source variants (supports both English
    /// `,` and Chinese `，` separators).
    static func parseSources(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == ";" || $0 == "；" })
            .map { sanitize(String($0)) }
            .filter { !$0.isEmpty }
    }

    @discardableResult
    func addTerm(_ raw: String, source: DictionarySource = .manual) throws -> VocabularyTerm {
        let term = Self.sanitize(raw)
        guard !term.isEmpty else { throw DictionaryStoreError.invalidInput }
        guard term.count <= Self.maxFieldLength else { throw DictionaryStoreError.tooLong }

        lock.lock()
        if terms.contains(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame }) {
            lock.unlock()
            throw DictionaryStoreError.duplicate
        }
        let item = VocabularyTerm(
            id: UUID(), term: term, isEnabled: true, source: source, createdAt: Date())
        terms.insert(item, at: 0)
        lock.unlock()
        persist()
        return item
    }

    @discardableResult
    func addTermsBulk(_ raw: String, source: DictionarySource = .manual) throws -> Int {
        let pieces = Self.parseSources(raw)
        guard !pieces.isEmpty else { throw DictionaryStoreError.invalidInput }
        var added = 0
        for p in pieces {
            if (try? addTerm(p, source: source)) != nil { added += 1 }
        }
        if added == 0 { throw DictionaryStoreError.duplicate }
        return added
    }

    /// Adds a replacement rule. If a rule for the same target already exists,
    /// new source variants merge into it and are tracked in a `LearningEvent`
    /// so Undo removes only the newly added variants. Conflicting mappings to a
    /// different target are rejected, never silently overwritten.
    @discardableResult
    func addRule(
        sourcesRaw: String, targetRaw: String,
        source kind: DictionarySource = .manual
    ) throws -> LearningEvent {
        let target = Self.sanitize(targetRaw)
        var sources = Self.parseSources(sourcesRaw)
        guard !target.isEmpty, !sources.isEmpty else { throw DictionaryStoreError.invalidInput }
        guard target.count <= Self.maxFieldLength, sources.allSatisfy({ $0.count <= Self.maxFieldLength })
        else { throw DictionaryStoreError.tooLong }

        lock.lock()
        // Drop source variants already present in the rule for this target, and
        // detect any variant mapped to a different target.
        var beforeSnapshots: [ReplacementRule] = []
        var targetRuleIndex: Int? = nil
        var existingTargetsBySource: [String: String] = [:]
        for (idx, rule) in rules.enumerated() {
            for s in rule.sources {
                existingTargetsBySource[s.lowercased()] = rule.target
            }
            if rule.target.caseInsensitiveCompare(target) == .orderedSame, targetRuleIndex == nil {
                targetRuleIndex = idx
            }
        }

        if let targetRuleIndex {
            let existingSourcesLower = Set(rules[targetRuleIndex].sources.map { $0.lowercased() })
            sources = sources.filter { !existingSourcesLower.contains($0.lowercased()) }
        }
        for s in sources {
            if let otherTarget = existingTargetsBySource[s.lowercased()],
                otherTarget.caseInsensitiveCompare(target) != .orderedSame
            {
                lock.unlock()
                throw DictionaryStoreError.conflict(existingTarget: otherTarget)
            }
        }

        var addedRuleIDs: [UUID] = []
        var modifiedBefore: [ReplacementRule] = []
        if sources.isEmpty {
            lock.unlock()
            throw DictionaryStoreError.duplicate
        }

        if let idx = targetRuleIndex {
            beforeSnapshots.append(rules[idx])
            modifiedBefore = beforeSnapshots
            rules[idx].sources.append(contentsOf: sources)
            rules[idx].updatedAt = Date()
        } else {
            let rule = ReplacementRule(
                id: UUID(), sources: sources, target: target, isEnabled: true,
                source: kind, createdAt: Date(), updatedAt: Date())
            rules.insert(rule, at: 0)
            addedRuleIDs.append(rule.id)
        }

        let event = LearningEvent(
            id: UUID(), timestamp: Date(), summary: target,
            addedTermIDs: [], addedRuleIDs: addedRuleIDs,
            modifiedRulesBefore: modifiedBefore, isUndone: false)
        events.insert(event, at: 0)
        if events.count > Self.maxEvents { events = Array(events.prefix(Self.maxEvents)) }
        lock.unlock()
        persist()
        return event
    }

    /// Entry point for automatic correction learning: adds a replacement rule
    /// and records a reversible event. Rejects conflicts/duplicates quietly.
    func learnReplacement(source: String, target: String) -> LearningEvent? {
        guard !CorrectionDiff.isPinyinLikePair(source: source, target: target) else {
            Diag.log("learn rejected pinyin-like pair: \(source) -> \(target)")
            return nil
        }
        do {
            return try addRule(sourcesRaw: source, targetRaw: target, source: .autoLearn)
        } catch {
            return nil
        }
    }

    /// Adds a learned term to Vocabulary with a reversible event for Undo.
    func learnTerm(_ raw: String) -> LearningEvent? {
        guard let item = try? addTerm(raw, source: .autoLearn) else { return nil }
        let event = LearningEvent(
            id: UUID(), timestamp: Date(), summary: item.term,
            addedTermIDs: [item.id], addedRuleIDs: [],
            modifiedRulesBefore: [], isUndone: false)
        lock.lock()
        events.insert(event, at: 0)
        events = Array(events.prefix(Self.maxEvents))
        lock.unlock()
        persist()
        return event
    }

    func updateRule(id: UUID, sourcesRaw: String, targetRaw: String) throws {
        let target = Self.sanitize(targetRaw)
        let sources = Self.parseSources(sourcesRaw)
        guard !target.isEmpty, !sources.isEmpty, target.count <= Self.maxFieldLength,
            sources.allSatisfy({ $0.count <= Self.maxFieldLength })
        else { throw DictionaryStoreError.invalidInput }

        lock.lock()
        guard let idx = rules.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        // Validate uniqueness of each source variant against other rules.
        let otherRules = rules.filter { $0.id != id }
        for other in otherRules {
            for s in sources {
                if other.sources.contains(where: { $0.caseInsensitiveCompare(s) == .orderedSame }) {
                    let isSameTarget = other.target.caseInsensitiveCompare(target) == .orderedSame
                    let messageTarget = other.target
                    lock.unlock()
                    throw isSameTarget
                        ? DictionaryStoreError.duplicate
                        : DictionaryStoreError.conflict(existingTarget: messageTarget)
                }
            }
        }
        rules[idx].sources = sources
        rules[idx].target = target
        rules[idx].updatedAt = Date()
        lock.unlock()
        persist()
    }

    func updateTerm(id: UUID, termRaw: String) throws {
        let term = Self.sanitize(termRaw)
        guard !term.isEmpty, term.count <= Self.maxFieldLength else { throw DictionaryStoreError.invalidInput }
        lock.lock()
        guard let idx = terms.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        if terms.enumerated().contains(where: { $0.offset != idx && $0.element.term.caseInsensitiveCompare(term) == .orderedSame }) {
            lock.unlock()
            throw DictionaryStoreError.duplicate
        }
        terms[idx].term = term
        lock.unlock()
        persist()
    }

    func toggleTerm(id: UUID, isEnabled: Bool) {
        lock.lock()
        if let idx = terms.firstIndex(where: { $0.id == id }) { terms[idx].isEnabled = isEnabled }
        lock.unlock()
        persist()
    }

    func toggleRule(id: UUID, isEnabled: Bool) {
        lock.lock()
        if let idx = rules.firstIndex(where: { $0.id == id }) { rules[idx].isEnabled = isEnabled }
        lock.unlock()
        persist()
    }

    func deleteTerm(id: UUID) {
        lock.lock()
        terms.removeAll { $0.id == id }
        lock.unlock()
        persist()
    }

    func deleteRule(id: UUID) {
        lock.lock()
        rules.removeAll { $0.id == id }
        lock.unlock()
        persist()
    }

    func applyCSVImport(terms newTerms: [String], rules newRules: [(sources: String, target: String)]) -> LearningEvent? {
        lock.lock()
        let previousEventIDs = Set(events.map(\.id))
        lock.unlock()
        var addedTermIDs: [UUID] = []
        var addedRuleIDs: [UUID] = []
        var modifiedBefore: [ReplacementRule] = []
        lock.lock()
        for raw in newTerms {
            let t = Self.sanitize(raw)
            guard !t.isEmpty, t.count <= Self.maxFieldLength else { continue }
            if !terms.contains(where: { $0.term.caseInsensitiveCompare(t) == .orderedSame }) {
                let item = VocabularyTerm(id: UUID(), term: t, isEnabled: true, source: .importFile, createdAt: Date())
                terms.insert(item, at: 0)
                addedTermIDs.append(item.id)
            }
        }
        lock.unlock()

        // Record rules added by comparing existing IDs before/after via snapshots.
        lock.lock()
        let rulesBefore = rules
        lock.unlock()
        for r in newRules {
            if let ev = try? addRule(sourcesRaw: r.sources, targetRaw: r.target, source: .importFile) {
                // Collect direct additions & merged variants for batch undo.
                for id in ev.addedRuleIDs where !addedRuleIDs.contains(id) { addedRuleIDs.append(id) }
                for mod in ev.modifiedRulesBefore {
                    if let beforeRule = rulesBefore.first(where: { $0.id == mod.id }),
                        !modifiedBefore.contains(where: { $0.id == beforeRule.id })
                    {
                        modifiedBefore.append(beforeRule)
                    }
                }
            }
        }
        let hasAnything = !addedTermIDs.isEmpty || !addedRuleIDs.isEmpty || !modifiedBefore.isEmpty
        guard hasAnything else { return nil }
        lock.lock()
        let batchEvent = LearningEvent(
            id: UUID(), timestamp: Date(), summary: "\(addedTermIDs.count + addedRuleIDs.count)",
            addedTermIDs: addedTermIDs, addedRuleIDs: addedRuleIDs,
            modifiedRulesBefore: modifiedBefore, isUndone: false)
        events.removeAll { !previousEventIDs.contains($0.id) }
        events.insert(batchEvent, at: 0)
        events = Array(events.prefix(Self.maxEvents))
        lock.unlock()
        persist()
        return batchEvent
    }

    /// Rolls back exactly the additions captured in `eventID`. Newly added
    /// items are removed; rules that only gained source variants have their
    /// pre-event variant list restored (without resurrecting deleted rules).
    @discardableResult
    func undo(learningEventID: UUID) -> Bool {
        lock.lock()
        guard let eventIdx = events.firstIndex(where: { $0.id == learningEventID }),
            !events[eventIdx].isUndone
        else {
            lock.unlock()
            return false
        }
        let event = events[eventIdx]
        let addedTermSet = Set(event.addedTermIDs)
        let addedRuleSet = Set(event.addedRuleIDs)
        terms.removeAll { addedTermSet.contains($0.id) }
        rules.removeAll { addedRuleSet.contains($0.id) }

        for before in event.modifiedRulesBefore {
            if let idx = rules.firstIndex(where: { $0.id == before.id }) {
                rules[idx].sources = before.sources
            }
        }
        events[eventIdx].isUndone = true
        lock.unlock()
        persist()
        return true
    }
}
