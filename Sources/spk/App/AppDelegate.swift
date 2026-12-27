import AVFoundation
import ApplicationServices
import Cocoa
import Combine
import Speech
import SwiftUI

@main
class AppDelegate: NSObject, NSApplicationDelegate, KeyboardManagerDelegate, SpeechManagerDelegate,
    NSMenuDelegate
{
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    var statusItem: NSStatusItem?
    let keyboardManager = KeyboardManager()
    let speechManager = SpeechManager()
    lazy var coordinator = makeCoordinator()

    private var settingsWindowController: SettingsWindowController?
    private let permissionGate = DictationPermissionGate()
    var historyMenuItem: NSMenuItem?
    var statsTodayItem: NSMenuItem?
    var statsWordsItem: NSMenuItem?
    var inputDeviceMenuItem: NSMenuItem?
    private var triggerHintItem: NSMenuItem?
    private var langMenuItem: NSMenuItem?
    private var llmMenuItem: NSMenuItem?
    private var permissionMenuItem: NSMenuItem?
    private var permissionItems: [String: NSMenuItem] = [:]
    private var cancellables = Set<AnyCancellable>()

    private enum PermissionKind: String, CaseIterable {
        case microphone
        case speechRecognition
        case accessibility
        case inputMonitoring

        var titleKey: String { "menu.permissions.\(rawValue)" }
        var purposeKey: String { "menu.permissions.\(rawValue).purpose" }

        var isGranted: Bool {
            switch self {
            case .microphone:
                return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            case .speechRecognition:
                return SFSpeechRecognizer.authorizationStatus() == .authorized
            case .accessibility:
                return AXIsProcessTrusted()
            case .inputMonitoring:
                return CGPreflightListenEventAccess()
            }
        }

        var settingsURL: String {
            switch self {
            case .microphone:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            case .speechRecognition:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            case .accessibility:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            case .inputMonitoring:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
            }
        }
    }

    private var statisticsTodayKey: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "statsCount_" + formatter.string(from: Date())
    }

    private var statisticsTotalWords: Int {
        get { UserDefaults.standard.integer(forKey: "statsTotalWords") }
        set { UserDefaults.standard.set(newValue, forKey: "statsTotalWords") }
    }

    private var statisticsTodayCount: Int {
        get { UserDefaults.standard.integer(forKey: statisticsTodayKey) }
        set { UserDefaults.standard.set(newValue, forKey: statisticsTodayKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diag.log("launch pid=\(ProcessInfo.processInfo.processIdentifier) trusted=\(AXIsProcessTrusted())")
        NSApp.setActivationPolicy(.accessory)  // Force LSUIElement behavior
        setupMenuBar()
        setupEditMenu()  // Enable Copy/Paste
        keyboardManager.delegate = self
        speechManager.delegate = self

        coordinator.onStateChanged = { [weak self] state in
            self?.updateMenuBarIcon(badgeColor: self?.badgeColor(for: state))
        }
        explainAccessibilityIfNeeded()

        // Register skills
        SkillRegistry.shared.register(DefaultPasteSkill())
        SkillRegistry.shared.register(FormatListSkill())
        SkillRegistry.shared.register(TranslateSkill())
        SkillRegistry.shared.register(OpenBrowserSkill())
        SkillRegistry.shared.register(OpenAppSkill())
        SkillRegistry.shared.register(OpenFinderSkill())
        SkillRegistry.shared.register(TypeTextSkill())
        SkillRegistry.shared.register(PressKeySkill())

        // Migrate old system_prompt.txt to default_paste.prompt if needed
        let oldPromptURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            ".config/spk/system_prompt.txt")
        let defaultPastePromptURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/spk/prompts/skills/default_paste.prompt")
        if FileManager.default.fileExists(atPath: oldPromptURL.path)
            && !FileManager.default.fileExists(atPath: defaultPastePromptURL.path)
        {
            try? FileManager.default.createDirectory(
                at: defaultPastePromptURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: oldPromptURL, to: defaultPastePromptURL)
        }

        // Ensure user prompts directory exists and copy defaults if needed
        PromptManager.shared.ensureUserPromptsDirectory()
        PromptManager.shared.copyBundledPromptToUserDirectory(path: "planner.prompt")
        PromptManager.shared.copyBundledPromptToUserDirectory(path: "skills/default_paste.prompt")
        PromptManager.shared.copyBundledPromptToUserDirectory(path: "skills/format_list.prompt")
        PromptManager.shared.copyBundledPromptToUserDirectory(path: "skills/translate.prompt")

        logPermissionStatus()

        let referenced = HistoryManager.shared.getEntries().compactMap { $0.audioFilename }
        AudioRecorderManager.shared.removeOrphanedAudioFiles(referencedFilenames: referenced)

        // Initial language
        speechManager.setLanguage(SettingsManager.shared.selectedLanguage)
        speechManager.prewarm()
        DictionaryStore.shared.migrateLegacyVocabularyIfNeeded(SettingsManager.shared.vocabulary)

        // Subscribe to settings changes so menu bar stays in sync with the settings window
        SettingsManager.shared.$isLLMEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMenuStates()
            }
            .store(in: &cancellables)

        SettingsManager.shared.$selectedLanguage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] lang in
                self?.speechManager.setLanguage(lang)
                self?.updateMenuStates()
            }
            .store(in: &cancellables)

        SettingsManager.shared.$selectedInputDeviceUID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.speechManager.prewarm()
            }
            .store(in: &cancellables)

        AudioDeviceManager.shared.startListeningForDeviceChanges { [weak self] in
            self?.updateInputDeviceMenu()
            self?.speechManager.prewarm()
        }
    }

    /// HIG Privacy pre-alert: show a custom explanation before a system alert
    /// with a single "Continue" button (never titled "Allow") and no Cancel/close
    /// controls. The button opens the system Accessibility prompt. Non-modal.
    private var accessibilityPreAlertWindow: NSWindow?

    /// HIG Privacy pre-alert: single "Continue" button (never "Allow"), no
    /// Cancel or window-close button, non-modal. Clicking it opens the macOS
    /// system Accessibility prompt.
    private func explainAccessibilityIfNeeded() {
        guard !AXIsProcessTrusted() else { return }
        guard accessibilityPreAlertWindow == nil else { return }
        Diag.log("permission: Accessibility not granted; showing pre-alert explanation")

        let view = AccessibilityPreAlertView {
            [weak self] in
            self?.accessibilityPreAlertWindow?.close()
            self?.accessibilityPreAlertWindow = nil
            let options = [
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = localized("perm.accessibility.title")
        window.styleMask = [.titled]  // No close button (HIG pre-alert guidance).
        window.isReleasedWhenClosed = false
        window.center()
        accessibilityPreAlertWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// HIG Privacy: never request microphone/speech/input-monitoring on launch;
    /// only read current statuses for diagnostics. Requests happen in
    /// `DictationPermissionGate` when the user actually dictates.
    private func logPermissionStatus() {
        Diag.log(
            "launch permission status mic=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) speech=\(SFSpeechRecognizer.authorizationStatus().rawValue) ax=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess())"
        )
    }

    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(
            withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.image = composedMenuBarIcon(badgeColor: nil)
        }

        let menu = NSMenu()

        // HIG Menus: icon treatment must be uniform within each menu group.
        // Group 1: hotkey discoverability info row (no icons).
        let hintItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        hintItem.isEnabled = false
        triggerHintItem = hintItem
        menu.addItem(hintItem)

        menu.addItem(NSMenuItem.separator())

        // Group 2: window-opening commands (all have icons).
        let settingsItem = NSMenuItem(
            title: localized("menu.settings"), action: #selector(openSettings),
            keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = menuIcon("gearshape")
        menu.addItem(settingsItem)

        let dictionaryItem = NSMenuItem(
            title: localized("menu.dictionaryManager"), action: #selector(openDictionaryManager),
            keyEquivalent: "")
        dictionaryItem.target = self
        dictionaryItem.image = menuIcon("character.book.closed")
        menu.addItem(dictionaryItem)

        menu.addItem(NSMenuItem.separator())

        // Group 3: toggle attribute — use native checkmark state, no decorative icon.
        let llmToggle = NSMenuItem(
            title: localized("menu.llm"), action: #selector(toggleLLM), keyEquivalent: "l")
        llmToggle.target = self
        llmToggle.state = SettingsManager.shared.isLLMEnabled ? .on : .off
        llmMenuItem = llmToggle
        menu.addItem(llmToggle)

        menu.addItem(NSMenuItem.separator())

        // Languages
        let langMenu = NSMenu()
        for lang in Language.allCases {
            let item = NSMenuItem(
                title: lang.displayName, action: #selector(changeLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang
            item.state = (lang == SettingsManager.shared.selectedLanguage) ? .on : .off
            langMenu.addItem(item)
        }
        let langMenuItem = NSMenuItem(
            title: localized("menu.language"), action: nil, keyEquivalent: "")
        langMenuItem.submenu = langMenu
        langMenuItem.image = menuIcon("globe")
        menu.addItem(langMenuItem)
        self.langMenuItem = langMenuItem

        // Input Device
        let deviceMenu = NSMenu()
        let deviceMenuItem = NSMenuItem(
            title: localized("menu.inputDevice"), action: nil, keyEquivalent: "")
        deviceMenuItem.submenu = deviceMenu
        deviceMenuItem.image = menuIcon("mic")
        menu.addItem(deviceMenuItem)
        self.inputDeviceMenuItem = deviceMenuItem

        // History
        let historyMenu = NSMenu()
        let historyMenuItem = NSMenuItem(
            title: String(format: localized("menu.history"), 0), action: nil, keyEquivalent: "")
        historyMenuItem.submenu = historyMenu
        historyMenuItem.image = menuIcon("clock")
        menu.addItem(historyMenuItem)
        self.historyMenuItem = historyMenuItem

        menu.addItem(NSMenuItem.separator())

        // Permissions & Statistics (grouped into a clean submenu, Blurt-style).
        let permissionMenu = NSMenu()
        for kind in PermissionKind.allCases {
            let item = NSMenuItem(
                title: localized(kind.titleKey),
                action: #selector(openPermissionSettings(_:)),
                keyEquivalent: "")
            item.target = self
            item.toolTip = String(
                format: localized("menu.permissions.purpose"), localized(kind.purposeKey))
            item.representedObject = kind.settingsURL
            permissionMenu.addItem(item)
            permissionItems[kind.rawValue] = item
        }
        permissionMenu.addItem(NSMenuItem.separator())

        let todayItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        todayItem.isEnabled = false
        todayItem.image = menuIcon("chart.bar")
        permissionMenu.addItem(todayItem)
        self.statsTodayItem = todayItem

        let wordsItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        wordsItem.isEnabled = false
        wordsItem.image = menuIcon("text.word.spacing")
        permissionMenu.addItem(wordsItem)
        self.statsWordsItem = wordsItem

        let permissionsItem = NSMenuItem(
            title: localized("menu.permissions"), action: nil, keyEquivalent: "")
        permissionsItem.submenu = permissionMenu
        menu.addItem(permissionsItem)
        permissionMenuItem = permissionsItem

        menu.addItem(NSMenuItem.separator())
        menu.addItem(
            NSMenuItem(
                title: localized("menu.quit"), action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"))
        menu.delegate = self
        statusItem?.menu = menu
        updateTriggerHint()
        updatePermissionMenu()
    }

    private func menuIcon(_ name: String, tint: NSColor? = nil) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            return nil
        }
        guard let tint else { return base }
        let configured =
            base.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [tint])) ?? base
        configured.isTemplate = false
        return configured
    }

    private func updateTriggerHint() {
        let settings = SettingsManager.shared
        let formatKey = settings.isHoldToSpeak ? "menu.hint.hold" : "menu.hint.toggle"
        triggerHintItem?.title = String(format: localized(formatKey), settings.triggerKey)
    }

    @objc func changeLanguage(_ sender: NSMenuItem) {
        if let lang = sender.representedObject as? Language {
            SettingsManager.shared.selectedLanguage = lang
            speechManager.setLanguage(lang)
            updateMenuStates()
        }
    }

    @objc func toggleLLM() {
        SettingsManager.shared.isLLMEnabled.toggle()
        updateMenuStates()
    }

    private func updateMenuStates() {
        if let langMenu = langMenuItem?.submenu {
            for item in langMenu.items {
                item.state =
                    (item.representedObject as? Language
                        == SettingsManager.shared.selectedLanguage) ? .on : .off
            }
        }
        llmMenuItem?.state = SettingsManager.shared.isLLMEnabled ? .on : .off
        updateTriggerHint()
    }

    @objc func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController()
        }
        settingsWindowController?.showSettings()
    }

    @objc func openDictionaryManager() {
        DictionaryManagerWindowController.shared.show()
    }

    // MARK: - KeyboardManagerDelegate
    func triggerPressed(down: Bool) {
        if down {
            coordinator.pressDown()
        } else {
            coordinator.pressUp()
        }
    }

    func triggerToggled() {
        coordinator.toggle()
    }

    func escapePressed() {
        coordinator.handleEscape()
    }

    // MARK: - SpeechManagerDelegate
    func speechManager(_ manager: SpeechManager, didUpdateText text: String) {
        coordinator.handlePartial(text)
    }

    func speechManager(_ manager: SpeechManager, didUpdateLevels levels: [Float]) {
        coordinator.handleLevels(levels)
    }

    func speechManager(_ manager: SpeechManager, didFinishWithText text: String) {
        coordinator.handleFinal(text)
    }

    func speechManager(_ manager: SpeechManager, didFailWithError error: Error) {
        coordinator.handleError(error)
    }

    // MARK: - Coordinator wiring

    private func makeCoordinator() -> RecordingCoordinator {
        RecordingCoordinator(
            speech: speechManager,
            hud: HUDController.shared,
            injector: ClipboardManager.shared,
            history: HistoryManager.shared,
            audio: RecordingAudioStore(
                start: {
                    guard SettingsManager.shared.isHistoryAudioEnabled else { return nil }
                    return AudioRecorderManager.shared.startRecording(identifier: "history")
                },
                stop: { AudioRecorderManager.shared.stopRecording(identifier: "history") }
            ),
            refinement: { text, completion in
                SkillPlanner.shared.plan(for: text) { result in
                    switch result {
                    case .success(let calls):
                        SkillExecutor.shared.execute(
                            calls: calls, originalText: text, completion: completion)
                    case .failure(let error):
                        completion(.failure(error))
                    }
                }
            },
            cleanupEnabled: { SettingsManager.shared.isFillerRemovalEnabled },
            vocabulary: { DictionaryStore.shared.activeTerms },
            keepInClipboard: { SettingsManager.shared.isCopyToClipboardEnabled },
            antiMisclickDelay: {
                let settings = SettingsManager.shared
                return settings.isAntiMisclickEnabled ? settings.antiMisclickDelay : 0
            },
            onTranscriptCommitted: { [weak self] text in
                self?.recordStatistics(for: text)
            },
            rules: { DictionaryStore.shared.activeRules },
            onTextPasted: { text in
                CorrectionLearner.shared.noteTextPasted(text)
            },
            permissionPreflight: { [permissionGate] completion in
                permissionGate.preflight(
                    provider: SettingsManager.shared.selectedSpeechProvider,
                    completion: completion)
            }
        )
    }

    private func recordStatistics(for text: String) {
        let wordCount = text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.count
        statisticsTodayCount += 1
        statisticsTotalWords += wordCount
    }

    private func badgeColor(for state: RecordingCoordinator.State) -> NSColor? {
        switch state {
        case .idle: return nil
        case .recording: return .systemRed
        case .transcribing, .inserting: return .systemBlue
        }
    }

    // MARK: - NSMenuDelegate
    func menuWillOpen(_ menu: NSMenu) {
        updateMenuStates()
        updateHistoryMenu()
        updateInputDeviceMenu()
        updatePermissionMenu()
        statsTodayItem?.title = String(
            format: localized("menu.statistics.today"), statisticsTodayCount)
        statsWordsItem?.title = String(
            format: localized("menu.statistics.words"), statisticsTotalWords)
    }

    private func updatePermissionMenu() {
        var allGranted = true
        for kind in PermissionKind.allCases {
            guard let item = permissionItems[kind.rawValue] else { continue }
            let granted = kind.isGranted
            allGranted = allGranted && granted
            // Action item (opens System Settings), not a toggle: colored status
            // icon communicates state by both shape and color, without checkmark.
            item.state = .off
            item.image = menuIcon(
                granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                tint: granted ? .systemGreen : .systemOrange)
        }
        permissionMenuItem?.image = menuIcon(
            allGranted ? "lock.shield" : "exclamationmark.shield",
            tint: allGranted ? nil : .systemOrange)
    }

    @objc func openPermissionSettings(_ sender: NSMenuItem) {
        guard let urlString = sender.representedObject as? String,
            let url = URL(string: urlString)
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateInputDeviceMenu() {
        guard let deviceMenu = inputDeviceMenuItem?.submenu else { return }
        deviceMenu.removeAllItems()

        let devices = AudioDeviceManager.shared.enumerateInputDevices()
        let systemDefaultItem = NSMenuItem(
            title: localized("menu.inputDevice.systemDefault"),
            action: #selector(changeInputDevice(_:)), keyEquivalent: "")
        systemDefaultItem.target = self
        systemDefaultItem.representedObject = nil
        systemDefaultItem.state = SettingsManager.shared.selectedInputDeviceUID.isEmpty ? .on : .off
        deviceMenu.addItem(systemDefaultItem)

        if !devices.isEmpty {
            deviceMenu.addItem(NSMenuItem.separator())
            for device in devices {
                let item = NSMenuItem(
                    title: device.name, action: #selector(changeInputDevice(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device.uid
                item.state =
                    (device.uid == SettingsManager.shared.selectedInputDeviceUID) ? .on : .off
                deviceMenu.addItem(item)
            }
        }
    }

    @objc func changeInputDevice(_ sender: NSMenuItem) {
        if let uid = sender.representedObject as? String {
            SettingsManager.shared.selectedInputDeviceUID = uid
        } else {
            SettingsManager.shared.selectedInputDeviceUID = ""
        }
        updateMenuStates()
    }

    private func updateHistoryMenu() {
        let entries = HistoryManager.shared.getEntries()
        historyMenuItem?.title = String(format: localized("menu.history"), entries.count)
        guard let historyMenu = historyMenuItem?.submenu else { return }
        historyMenu.removeAllItems()

        if entries.isEmpty {
            let item = NSMenuItem(
                title: localized("menu.history.empty"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            historyMenu.addItem(item)
        } else {
            for entry in entries.prefix(10) {
                let text = entry.refinedText ?? entry.originalText
                // HIG Menus: keep submenus to a single level. Clicking a row pastes
                // directly; holding Option swaps in a single alternate action.
                let item = NSMenuItem(
                    title: Self.historyMenuTitle(for: text),
                    action: #selector(pasteHistoryItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry
                historyMenu.addItem(item)

                let copyAlt = NSMenuItem(
                    title: localized("menu.history.copy"),
                    action: #selector(copyHistoryItem(_:)), keyEquivalent: "")
                copyAlt.target = self
                copyAlt.representedObject = entry
                copyAlt.keyEquivalentModifierMask = [.option]
                copyAlt.isAlternate = true
                historyMenu.addItem(copyAlt)
            }
            if entries.count > 10 {
                let moreItem = NSMenuItem(
                    title: String(format: localized("menu.history.more"), entries.count - 10),
                    action: nil, keyEquivalent: "")
                moreItem.isEnabled = false
                historyMenu.addItem(moreItem)
            }
            historyMenu.addItem(NSMenuItem.separator())
        }

        // Bottom group: text-only items without icons so icon treatment stays
        // uniform; kept visible and disabled when unavailable (HIG).
        let latestAudioEntry = entries.first {
            guard let filename = $0.audioFilename else { return false }
            let url = AudioRecorderManager.shared.urlForAudio(named: filename)
            return FileManager.default.fileExists(atPath: url.path)
        }
        let playItem = NSMenuItem(
            title: localized("menu.history.openLatestAudio"),
            action: #selector(openHistoryAudio(_:)), keyEquivalent: "")
        playItem.target = self
        playItem.representedObject = latestAudioEntry
        playItem.isEnabled = latestAudioEntry != nil
        historyMenu.addItem(playItem)

        let clearItem = NSMenuItem(
            title: localized("menu.history.clear"), action: #selector(clearHistory(_:)),
            keyEquivalent: "")
        clearItem.target = self
        clearItem.isEnabled = !entries.isEmpty
        historyMenu.addItem(clearItem)
    }

    /// Compact single-line menu label using the typographic ellipsis (…).
    static func historyMenuTitle(for raw: String, maxChars: Int = 34) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard collapsed.count > maxChars else { return collapsed }
        return String(collapsed.prefix(maxChars - 1)) + "…"
    }

    @objc func copyHistoryItem(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? HistoryEntry else { return }
        let text = entry.refinedText ?? entry.originalText
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @objc func pasteHistoryItem(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? HistoryEntry else { return }
        let text = entry.refinedText ?? entry.originalText
        // The target recorded for the last dictation may be stale by now.
        ClipboardManager.shared.captureTarget()
        ClipboardManager.shared.pasteText(text, keepInClipboard: true)
    }

    @objc func openHistoryAudio(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? HistoryEntry,
            let filename = entry.audioFilename
        else { return }
        let url = AudioRecorderManager.shared.urlForAudio(named: filename)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func viewOriginalHistoryItem(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? HistoryEntry else { return }
        let alert = NSAlert()
        alert.messageText = localized("menu.history.original.title")
        alert.informativeText = entry.originalText
        alert.alertStyle = .informational
        // 复制按钮先添加，使其成为主按钮（蓝色）
        alert.addButton(withTitle: localized("menu.history.original.copy"))
        alert.addButton(withTitle: localized("menu.history.original.close"))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(entry.originalText, forType: .string)
        }
    }

    @objc func clearHistory(_ sender: NSMenuItem?) {
        let alert = NSAlert()
        alert.messageText = localized("menu.history.clear.title")
        alert.informativeText = localized("menu.history.clear.message")
        alert.alertStyle = .warning
        alert.addButton(withTitle: localized("menu.history.clear.confirm"))
        alert.addButton(withTitle: localized("menu.history.clear.cancel"))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            HistoryManager.shared.clearHistory()
            updateHistoryMenu()
        }
    }

    private func updateMenuBarIcon(badgeColor: NSColor? = nil) {
        guard let button = statusItem?.button else { return }
        button.image = composedMenuBarIcon(badgeColor: badgeColor)
    }

    private func composedMenuBarIcon(badgeColor: NSColor?) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            if let base = NSImage(
                systemSymbolName: "waveform.and.mic", accessibilityDescription: "Spk")
            {
                let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))
                let configured = base.withSymbolConfiguration(config) ?? base
                configured.draw(in: rect)
            }
            if let color = badgeColor {
                let badgeRadius: CGFloat = 3
                let badgeRect = NSRect(
                    x: rect.maxX - badgeRadius * 2.2,
                    y: rect.maxY - badgeRadius * 2.2,
                    width: badgeRadius * 2,
                    height: badgeRadius * 2
                )
                color.setFill()
                NSBezierPath(ovalIn: badgeRect).fill()
            }
            return true
        }
        return image
    }
}

/// HIG Privacy pre-alert content: explains benefit and the path to change it
/// later, then presents exactly one button titled "Continue" (`perm.continue`).
private struct AccessibilityPreAlertView: View {
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(localized("perm.accessibility.title"), systemImage: "hand.raised")
                .font(.headline)

            Text(localized("perm.accessibility.message"))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)

            Text(localized("perm.opensSystemPrompt"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(localized("perm.continue"), action: onContinue)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .tint(SpkBrand.accent)
    }
}
