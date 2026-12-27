import ApplicationServices
import Cocoa
import Foundation

/// Observes what a user manually edits after Spk pastes dictated text.
/// Uses an AXObserver for live value changes plus a 0.2s polling fallback, all
/// off the main thread with a 0.15s AX messaging timeout. When the field is
/// cleared (message sent), the last captured edit is finalized rather than
/// discarded.
final class CorrectionLearner {
    static let shared = CorrectionLearner()

    private let queue = DispatchQueue(label: "com.spk.correction-learner", qos: .utility)
    private let defaults: UserDefaults
    private var generation = 0
    private var session: Session?
    private var axObserver: AXObserver?
    private var observedElement: AXUIElement?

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
        var sawMarkedText: Bool = false
        var clearedAt: Date? = nil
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
            self.teardownObserver()
            self.queue.asyncAfter(deadline: .now() + 0.4) {
                self.captureAndStart(
                    text: text, pid: pid, generation: gen, observationSeconds: seconds)
            }
        }
        Diag.log("learn armed for pasted text (\(text.count) chars, pid \(pid))")
    }

    func cancelActiveSession() {
        queue.async {
            self.generation += 1
            self.session = nil
            self.teardownObserver()
        }
    }

    private func captureAndStart(
        text: String, pid: pid_t, generation: Int, observationSeconds: TimeInterval, attempt: Int = 0
    ) {
        guard generation == self.generation, !SecureInput.isEnabled else { return }
        if session != nil, session?.generation == generation { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        guard let focused = copyElementAttribute(appElement, kAXFocusedUIElementAttribute) else {
            retryCaptureOrGiveUp(
                reason: "no AX focused element", text: text, pid: pid, generation: generation,
                observationSeconds: observationSeconds, attempt: attempt)
            return
        }
        AXUIElementSetMessagingTimeout(focused, 0.15)
        guard let fieldText = copyTextValue(focused) else {
            retryCaptureOrGiveUp(
                reason: "field text unreadable or secure", text: text, pid: pid, generation: generation,
                observationSeconds: observationSeconds, attempt: attempt)
            return
        }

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
        guard let range = bestRange, range.length > 0 else {
            retryCaptureOrGiveUp(
                reason: "pasted text not found in AX field", text: text, pid: pid, generation: generation,
                observationSeconds: observationSeconds, attempt: attempt)
            return
        }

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
        Diag.log("learn watching insert (obs=\(Int(observationSeconds))s)")

        installObserver(pid: pid, element: focused)

        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.poll(generation: generation)
        }
    }

    private func retryCaptureOrGiveUp(
        reason: String, text: String, pid: pid_t, generation: Int, observationSeconds: TimeInterval,
        attempt: Int
    ) {
        if attempt < 2 {
            Diag.log("learn capture retry \(attempt + 1): \(reason)")
            queue.asyncAfter(deadline: .now() + 0.7) {
                self.captureAndStart(
                    text: text, pid: pid, generation: generation,
                    observationSeconds: observationSeconds, attempt: attempt + 1)
            }
            return
        }
        Diag.log("learn skip: \(reason)")
    }

    // MARK: - Observation

    /// Reads the current field state and updates the session. Must run on `queue`.
    private func observeField(now: Date) -> (work: Session, composing: Bool, empty: Bool)? {
        guard let current = session else { return nil }
        var work = current

        if SecureInput.isEnabled {
            Diag.log("learn abort: secure input enabled")
            endSession()
            return nil
        }

        // While the user is composing with an IME (e.g. typing Pinyin like
        // "xian shi" before choosing 显示), AXValue contains the uncommitted
        // marked text. Never snapshot that buffer as an edit: hold the timer
        // until the composition clears and real characters appear.
        let composing = hasMarkedText(current.targetElement)
        if composing {
            if !work.sawMarkedText {
                Diag.log("learn hold: IME marked text active")
            }
            work.sawMarkedText = true
            work.lastChangeAt = now
            session = work
            return (work, true, false)
        }

        guard let fieldText = copyTextValue(current.targetElement) else {
            return (work, false, false)
        }

        if fieldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if work.clearedAt == nil {
                work.clearedAt = now
                session = work
            }
            return (work, false, true)
        }

        guard let slice = Self.locateSlice(
            in: fieldText, before: current.before, after: current.after,
            anchorLocation: current.anchorLocation, insertedLength: current.insertedText.count)
        else {
            return (work, false, false)
        }
        if slice.isEmpty {
            if work.clearedAt == nil {
                work.clearedAt = now
                session = work
            }
            return (work, false, true)
        }

        if work.clearedAt != nil {
            Diag.log("learn: text reappeared after clear, continuing session")
            work.clearedAt = nil
        }
        if slice != work.lastSlice {
            work.lastSlice = slice
            work.lastChangeAt = now
            session = work
            if current.sawMarkedText {
                Diag.log("learn: IME composition cleared, settle timer reset")
            }
        }
        return (work, false, false)
    }

    private func poll(generation: Int) {
        let enabled = defaults.object(forKey: DictionaryStore.autoLearnEnabledKey) as? Bool ?? true
        guard generation == self.generation, enabled, let current = session,
            current.generation == generation
        else { return }

        let now = Date()
        guard let obs = observeField(now: now) else { return }

        if obs.empty {
            // Wait briefly for text to reappear (select-all + retype); only a
            // field that stays empty is a send/clear.
            let clearedAt = obs.work.clearedAt ?? now
            if now.timeIntervalSince(clearedAt) >= 1.2 {
                finishAfterFieldCleared(obs.work)
                return
            }
            queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.poll(generation: generation)
            }
            return
        }

        let work = session ?? obs.work
        var focusLeft = false
        var cursorInSlice = false
        if let newFocused = copyElementAttribute(work.appElement, kAXFocusedUIElementAttribute),
            !CFEqual(newFocused, work.targetElement)
        {
            focusLeft = true
        }
        if let cursor = selectionLocation(in: work.targetElement),
            let fieldText = copyTextValue(work.targetElement),
            let sliceRange = Self.locateSliceRange(
                in: fieldText, before: work.before, after: work.after,
                anchorLocation: work.anchorLocation, insertedLength: work.insertedText.count),
            cursor >= sliceRange.location && cursor <= NSMaxRange(sliceRange)
        {
            // User's cursor is still right inside/at the end of the text being
            // edited — they may be mid-word. Use a longer settle threshold.
            cursorInSlice = true
        }

        let sinceChange = now.timeIntervalSince(work.lastChangeAt)
        let settleSeconds: TimeInterval = cursorInSlice ? 5.0 : 3.0
        let settledEdit = work.lastSlice != work.insertedText && sinceChange >= settleSeconds
        let commitOnFocusLoss =
            !obs.composing && focusLeft && work.lastSlice != work.insertedText && sinceChange >= 0.4
        // Give extra grace if the observation window ends mid-composition so
        // we never cut off active Pinyin composition and snapshot letters.
        let elapsed = now.timeIntervalSince(work.startedAt)
        let timedOut = elapsed >= work.observationSeconds + (obs.composing ? 20.0 : 0.0)

        if !obs.composing && (settledEdit || commitOnFocusLoss || timedOut) {
            let reason = settledEdit ? "settled" : (commitOnFocusLoss ? "focus" : "timeout")
            finalizeSession(work, reason: reason)
            return
        }

        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.poll(generation: generation)
        }
    }

    private func finishAfterFieldCleared(_ work: Session) {
        if work.lastSlice != work.insertedText {
            // Field was sent/cleared right after editing: learn what the user
            // had before it disappeared.
            finalizeSession(work, reason: "sent")
        } else {
            Diag.log("learn session ended: field cleared without edit")
            endSession()
        }
    }

    private func finalizeSession(_ work: Session, reason: String) {
        endSession()
        guard work.lastSlice != work.insertedText else {
            Diag.log("learn session ended: no change")
            return
        }
        Diag.log("learn finalize (\(reason)): (\(work.insertedText.count)->\(work.lastSlice.count) chars)")
        let ctxBefore = String(work.before.suffix(20))
        let ctxAfter = String(work.after.prefix(20))
        let aiEnabled = defaults.object(forKey: DictionaryStore.aiJudgeEnabledKey) as? Bool ?? true
        let originalSlice = work.insertedText
        let finalSlice = work.lastSlice
        DispatchQueue.main.async {
            self.applyLearnedResult(
                original: originalSlice, corrected: finalSlice,
                contextBefore: ctxBefore, contextAfter: ctxAfter, tryAI: aiEnabled)
        }
    }

    private func endSession() {
        session = nil
        teardownObserver()
    }

    // MARK: - AXObserver

    /// Internal for the C callback trampoline.
    func handleAXValueChangedOnQueue() {
        queue.async { [weak self] in
            guard let self else { return }
            let enabled = self.defaults.object(forKey: DictionaryStore.autoLearnEnabledKey) as? Bool ?? true
            guard enabled, self.session != nil else { return }
            let now = Date()
            guard let obs = self.observeField(now: now) else { return }
            _ = obs
        }
    }

    private func installObserver(pid: pid_t, element: AXUIElement) {
        teardownObserver()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session != nil else { return }
            let callback: AXObserverCallback = { _, _, _, refcon in
                guard let refcon else { return }
                let learner = Unmanaged<CorrectionLearner>.fromOpaque(refcon).takeUnretainedValue()
                learner.handleAXValueChangedOnQueue()
            }
            var observer: AXObserver?
            guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            AXObserverAddNotification(observer, element, kAXValueChangedNotification as CFString, refcon)
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.axObserver = observer
            self.observedElement = element
        }
    }

    private func teardownObserver() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let observer = self.axObserver else { return }
            if let element = self.observedElement {
                AXObserverRemoveNotification(observer, element, kAXValueChangedNotification as CFString)
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.axObserver = nil
            self.observedElement = nil
        }
    }

    // MARK: - Learning application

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
                    let summary = judgment.changes.map { "\($0.source)->\($0.target)(\($0.kind.rawValue))" }
                        .joined(separator: ", ")
                    Diag.log("learn AI verdict: learn=\(judgment.shouldLearn) \(summary)")
                    self?.commitJudgment(judgment)
                case .failure(let error):
                    Diag.log("learn AI failed (\(error.localizedDescription)), local fallback")
                    self?.commitLocalFallback(original: original, corrected: corrected)
                }
            }
            return
        }
        if Self.isRewrite(original: original, current: corrected) {
            Diag.log("learn skip: local fallback sees whole-passage rewrite")
            return
        }
        Diag.log("learn using local fallback (aiEnabled=\(tryAI))")
        commitLocalFallback(original: original, corrected: corrected)
    }

    private func commitJudgment(_ judgment: LLMManager.CorrectionJudgment) {
        guard judgment.shouldLearn else { return }
        var groups: [(label: String, events: [LearningEvent])] = []
        for change in judgment.changes {
            var evs: [LearningEvent] = []
            // Always capture the source → target replacement mapping too, even
            // when the target is also added to vocabulary for bias.
            if let ruleEvent = DictionaryStore.shared.learnReplacement(
                source: change.source, target: change.target)
            {
                evs.append(ruleEvent)
            }
            if change.kind == .vocab, let termEvent = DictionaryStore.shared.learnTerm(change.target) {
                evs.append(termEvent)
            }
            guard !evs.isEmpty else { continue }
            if let idx = groups.firstIndex(where: { $0.label == change.target }) {
                groups[idx].events.append(contentsOf: evs)
            } else {
                groups.append((label: change.target, events: evs))
            }
        }
        if !groups.isEmpty {
            VocabularyToastController.shared.showLearnedGroups(groups)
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
        guard let range = locateSliceRange(
            in: fieldText, before: before, after: after,
            anchorLocation: anchorLocation, insertedLength: insertedLength)
        else { return nil }
        return (fieldText as NSString).substring(with: range)
    }

    private static func locateSliceRange(
        in fieldText: String, before: String, after: String,
        anchorLocation: Int, insertedLength: Int
    ) -> NSRange? {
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
            guard searchLen > 0 else { return nil }
            let r = ns.range(of: after, options: [], range: NSRange(location: startLoc, length: searchLen))
            guard r.location != NSNotFound else { return nil }
            endLoc = r.location
        }
        guard endLoc >= startLoc else { return nil }
        return NSRange(location: startLoc, length: endLoc - startLoc)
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

    private func hasMarkedText(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXMarkedTextRange" as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return false }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return false }
        return range.length > 0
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
