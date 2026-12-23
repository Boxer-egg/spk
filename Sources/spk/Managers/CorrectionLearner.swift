import ApplicationServices
import Cocoa
import Foundation

/// Observes what a user manually edits after Spk pastes dictated text, using
/// low-frequency polling of the focused Accessibility element (no global key
/// hooks, all AX calls run off the main thread with a 0.15s messaging timeout).
final class CorrectionLearner {
    static let shared = CorrectionLearner()

    private let queue = DispatchQueue(label: "com.spk.correction-learner", qos: .utility)
    private let defaults: UserDefaults
    private var generation = 0
    private var session: Session?

    private struct Session {
        let id: UUID
        let generation: Int
        let appElement: AXUIElement
        let targetElement: AXUIElement
        let insertedText: String
        let before: String
        let after: String
        let anchorLocation: Int
        let observationSeconds: TimeInterval
        let startedAt: Date
        var lastSlice: String
        var lastChangeAt: Date
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func noteTextPasted(_ text: String) {
        // Respect UserDefaults default (true when unset).
        let enabled = defaults.object(forKey: DictionaryStore.autoLearnEnabledKey) as? Bool ?? true
        guard enabled else { return }
        guard AXIsProcessTrusted(), !SecureInput.isEnabled else { return }
        guard !text.isEmpty, text.count <= 4000 else { return }
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
            frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return }

        let pid = frontApp.processIdentifier
        let seconds = TimeInterval(max(10, defaults.integer(forKey: DictionaryStore.observationSecondsKey)))
        queue.async { [weak self] in
            guard let self else { return }
            self.generation += 1
            let gen = self.generation
            self.session = nil
            self.queue.asyncAfter(deadline: .now() + 0.4) {
                self.captureAndStart(
                    text: text, pid: pid, generation: gen, observationSeconds: seconds)
            }
        }
    }

    func cancelActiveSession() {
        queue.async {
            self.generation += 1
            self.session = nil
        }
    }

    private func captureAndStart(
        text: String, pid: pid_t, generation: Int, observationSeconds: TimeInterval
    ) {
        guard generation == self.generation, !SecureInput.isEnabled else { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        guard let focused = copyElementAttribute(appElement, kAXFocusedUIElementAttribute) else {
            return
        }
        AXUIElementSetMessagingTimeout(focused, 0.15)
        guard let fieldText = copyTextValue(focused) else { return }

        let ns = fieldText as NSString
        var bestRange: NSRange?
        var bestDistance = Int.max
        var searchLocation = 0
        while searchLocation < ns.length {
            let r = ns.range(
                of: text, options: [], range: NSRange(location: searchLocation, length: ns.length - searchLocation))
            guard r.location != NSNotFound else { break }
            let endLoc = NSMaxRange(r)
            let selLoc = selectionLocation(in: focused) ?? endLoc
            let dist = abs(selLoc - endLoc)
            if dist < bestDistance {
                bestDistance = dist
                bestRange = r
            }
            searchLocation = NSMaxRange(r)
        }
        guard let range = bestRange, range.length > 0 else { return }

        let start = range.location
        let end = NSMaxRange(range)
        let beforeStart = max(0, start - 40)
        let before = ns.substring(with: NSRange(location: beforeStart, length: start - beforeStart))
        let afterLen = min(40, ns.length - end)
        let after = ns.substring(with: NSRange(location: end, length: afterLen))

        let now = Date()
        session = Session(
            id: UUID(), generation: generation, appElement: appElement, targetElement: focused,
            insertedText: text, before: before, after: after, anchorLocation: start,
            observationSeconds: observationSeconds, startedAt: now,
            lastSlice: text, lastChangeAt: now)

        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.poll(generation: generation)
        }
    }

    private func poll(generation: Int) {
        let enabled = defaults.object(forKey: DictionaryStore.autoLearnEnabledKey) as? Bool ?? true
        guard generation == self.generation, enabled, let current = session,
            current.generation == generation
        else { return }

        if SecureInput.isEnabled {
            session = nil
            return
        }

        let now = Date()
        var work = current
        var focusLeft = false

        if let newFocused = copyElementAttribute(current.appElement, kAXFocusedUIElementAttribute),
            !CFEqual(newFocused, current.targetElement)
        {
            focusLeft = true
        }

        if let fieldText = copyTextValue(current.targetElement),
            let slice = Self.locateSlice(
                in: fieldText, before: current.before, after: current.after,
                anchorLocation: current.anchorLocation, insertedLength: current.insertedText.count)
        {
            if Self.isRewrite(original: current.insertedText, current: slice) {
                session = nil
                return
            }
            if slice != work.lastSlice {
                work.lastSlice = slice
                work.lastChangeAt = now
                session = work
            }
        }

        let elapsed = now.timeIntervalSince(current.startedAt)
        let sinceChange = now.timeIntervalSince(work.lastChangeAt)
        let settledEdit = work.lastSlice != current.insertedText && sinceChange >= 3.0
        let commitOnFocusLoss = focusLeft && work.lastSlice != current.insertedText && sinceChange >= 0.4
        let timedOut = elapsed >= current.observationSeconds

        if settledEdit || commitOnFocusLoss || timedOut {
            session = nil
            let originalSlice = current.insertedText
            let finalSlice = work.lastSlice
            guard originalSlice != finalSlice else { return }
            let ctxBefore = String(current.before.suffix(20))
            let ctxAfter = String(current.after.prefix(20))
            let aiEnabled = defaults.object(forKey: DictionaryStore.aiJudgeEnabledKey) as? Bool ?? true
            DispatchQueue.main.async {
                self.applyLearnedResult(
                    original: originalSlice, corrected: finalSlice,
                    contextBefore: ctxBefore, contextAfter: ctxAfter, tryAI: aiEnabled)
            }
            return
        }

        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.poll(generation: generation)
        }
    }

    private func applyLearnedResult(
        original: String, corrected: String, contextBefore: String, contextAfter: String, tryAI: Bool
    ) {
        if tryAI, !SettingsManager.shared.apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            LLMManager.shared.judgeCorrection(
                original: original, corrected: corrected,
                contextBefore: contextBefore, contextAfter: contextAfter
            ) { [weak self] result in
                switch result {
                case .success(let judgment):
                    self?.commitJudgment(judgment)
                case .failure:
                    self?.commitLocalFallback(original: original, corrected: corrected)
                }
            }
            return
        }
        commitLocalFallback(original: original, corrected: corrected)
    }

    private func commitJudgment(_ judgment: LLMManager.CorrectionJudgment) {
        guard judgment.shouldLearn else { return }
        var learned: [(LearningEvent, String)] = []
        switch judgment.kind {
        case .rule:
            if let ev = DictionaryStore.shared.learnReplacement(source: judgment.source, target: judgment.target) {
                learned.append((ev, judgment.target))
            }
        case .vocab:
            if let ev = DictionaryStore.shared.learnTerm(judgment.target) {
                learned.append((ev, judgment.target))
            }
        }
        if !learned.isEmpty {
            VocabularyToastController.shared.showLearned(learned)
        }
    }

    private func commitLocalFallback(original: String, corrected: String) {
        let candidates = CorrectionDiff.extract(original: original, corrected: corrected)
        var learned: [(LearningEvent, String)] = []
        for c in candidates {
            if let ev = DictionaryStore.shared.learnReplacement(source: c.source, target: c.target) {
                learned.append((ev, c.target))
            }
        }
        if !learned.isEmpty {
            VocabularyToastController.shared.showLearned(learned)
        }
    }

    // MARK: - Pure helpers (unit-tested)

    /// Extracts the current text inside the saved before/after context anchors.
    static func locateSlice(
        in fieldText: String, before: String, after: String,
        anchorLocation: Int, insertedLength: Int
    ) -> String? {
        let ns = fieldText as NSString
        let length = ns.length

        let startLoc: Int
        if before.isEmpty {
            startLoc = min(max(0, anchorLocation), length)
        } else {
            var bestEnd = -1
            var bestDist = Int.max
            var pos = 0
            while pos < length {
                let r = ns.range(of: before, options: [], range: NSRange(location: pos, length: length - pos))
                guard r.location != NSNotFound else { break }
                let end = NSMaxRange(r)
                let dist = abs(end - anchorLocation)
                if dist < bestDist { bestDist = dist; bestEnd = end }
                pos = r.location + 1
            }
            guard bestEnd >= 0 else { return nil }
            startLoc = bestEnd
        }

        guard startLoc <= length else { return nil }
        let maxWindow = insertedLength * 2 + 160
        let endLoc: Int
        if after.isEmpty {
            endLoc = length
        } else {
            let searchLen = min(length - startLoc, maxWindow)
            guard searchLen > 0 else { return "" }
            let r = ns.range(of: after, options: [], range: NSRange(location: startLoc, length: searchLen))
            guard r.location != NSNotFound else { return nil }
            endLoc = r.location
        }
        guard endLoc >= startLoc else { return nil }
        return ns.substring(with: NSRange(location: startLoc, length: endLoc - startLoc))
    }

    /// Returns true when the edit is too large to be fixing misheard words
    /// (i.e. the user deleted and rewrote the passage).
    static func isRewrite(original: String, current: String) -> Bool {
        if current.isEmpty { return true }
        let a = Array(original.prefix(300))
        let b = Array(current.prefix(300))
        let distance = levenshtein(a, b)
        let denominator = max(a.count, b.count)
        guard denominator > 0 else { return false }
        return Double(distance) / Double(denominator) > 0.45
    }

    private static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        var prev = [Int](repeating: 0, count: b.count + 1)
        var curr = prev
        for j in 0...b.count { prev[j] = j }
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }

    // MARK: - AX helpers

    private func copyElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private func copyTextValue(_ element: AXUIElement) -> String? {
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if (subrole as? String) == "AXSecureTextField" { return nil }

        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
            let str = value as? String
        else { return nil }
        guard str.count <= 30_000 else { return nil }
        return str
    }

    private func selectionLocation(in element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range.location
    }
}
