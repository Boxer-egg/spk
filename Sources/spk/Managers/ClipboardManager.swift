import AppKit
import Carbon.HIToolbox
import CoreGraphics

enum InjectionOutcome: Equatable {
    case pasted
    /// Accessibility permission or Secure Event Input stopped the keystroke;
    /// the text was left on the clipboard so it can still be pasted by hand.
    case leftOnClipboard
    case blockedBySecureInput(String?)
}

class ClipboardManager {
    static let shared = ClipboardManager()

    /// Chromium apps (Slack, VS Code, Discord) read the pasteboard
    /// asynchronously, so restoring too early hands the renderer stale data and
    /// the paste silently produces nothing. Native apps read synchronously on
    /// ⌘V and are unaffected. Kept as short as the async readers tolerate to
    /// shrink the window where a manual ⌘V would double-paste.
    private static let restoreDelay: TimeInterval = 0.5

    /// Lets the pasteboard server round-trip complete before ⌘V.
    private static let prePasteDelay: TimeInterval = 0.03

    /// `NX_DEVICELCMDKEYMASK` — "left command physically down". Carbon-era, Qt
    /// and Java apps read the device-dependent bits and ignore a bare command
    /// flag.
    private static let deviceLeftCommand: UInt64 = 0x0000_0008

    private static let sessionType = NSPasteboard.PasteboardType("com.spk.session")
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private var targetApp: NSRunningApplication?

    /// Records which app to paste into. Called the moment recording starts,
    /// before the HUD appears, so the target can't be mistaken for our own panel.
    func captureTarget() {
        targetApp = NSWorkspace.shared.frontmostApplication
    }

    func pasteText(
        _ text: String, keepInClipboard: Bool,
        completion: ((InjectionOutcome) -> Void)? = nil
    ) {
        let saved = PasteboardSnapshot.capture()
        let sessionID = UUID().uuidString
        let changeCount = placeOnClipboard(text, sessionID: sessionID, transient: !keepInClipboard)

        // Without Accessibility, synthetic events are dropped. Leave the text
        // where the user can still get at it.
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.async { completion?(.leftOnClipboard) }
            return
        }

        if SecureInput.isEnabled {
            let holder = SecureInput.holderName()
            NSLog("Spk: paste blocked by secure input held by \(holder ?? "another app")")
            DispatchQueue.main.async { completion?(.blockedBySecureInput(holder)) }
            return
        }

        activateTarget { [weak self] in
            guard let self else { return }
            self.waitForModifiersToClear {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.prePasteDelay) {
                    self.postCommandV()
                    if !keepInClipboard {
                        self.scheduleRestore(saved, changeCount: changeCount, sessionID: sessionID)
                    }
                    completion?(.pasted)
                }
            }
        }
    }

    private func placeOnClipboard(_ text: String, sessionID: String, transient: Bool) -> Int {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setString(sessionID, forType: Self.sessionType)
        if transient {
            pasteboard.setString("", forType: Self.transientType)
        }
        return pasteboard.changeCount
    }

    /// The HUD is a non-activating panel, so the target normally still has
    /// focus. When it doesn't (the settings window was open, say), bring it
    /// back before typing.
    private func activateTarget(then next: @escaping () -> Void) {
        guard let target = targetApp, !target.isActive else {
            next()
            return
        }
        target.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: next)
    }

    /// A held Fn / Control would turn ⌘V into another combination. Wait for the
    /// keys to come up, but never longer than this.
    private func waitForModifiersToClear(
        timeout: TimeInterval = 0.6, then next: @escaping () -> Void
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        let watched: NSEvent.ModifierFlags = [.command, .shift, .option, .control, .function]

        func poll() {
            if NSEvent.modifierFlags.intersection(watched).isEmpty || Date() >= deadline {
                next()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: poll)
        }
        poll()
    }

    /// Posts a full ⌘V as four events (Command down, V down, V up, Command up).
    /// A lone V with `.maskCommand` works for native apps, but Chromium/Electron
    /// rebuilds modifier state from the raw event stream and needs a genuine
    /// Command keyDown or the paste silently does nothing.
    private func postCommandV() {
        // A private source has its own modifier state, so nothing ambient can
        // bleed into the events we create.
        guard let source = CGEventSource(stateID: .privateState) else { return }

        let commandFlags = CGEventFlags(
            rawValue: CGEventFlags.maskCommand.rawValue | Self.deviceLeftCommand)
        let commandKey = CGKeyCode(kVK_Command)
        let vKey = CGKeyCode(kVK_ANSI_V)

        func post(_ key: CGKeyCode, down: Bool, flags: CGEventFlags, after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let event = CGEvent(
                    keyboardEventSource: source, virtualKey: key, keyDown: down)
                else { return }
                event.flags = flags
                event.post(tap: .cghidEventTap)
            }
        }

        let step: TimeInterval = 0.01
        post(commandKey, down: true, flags: commandFlags, after: 0)
        post(vKey, down: true, flags: commandFlags, after: step)
        post(vKey, down: false, flags: commandFlags, after: step * 2)
        post(commandKey, down: false, flags: [], after: step * 3)
    }

    private func scheduleRestore(
        _ saved: [[NSPasteboard.PasteboardType: Data]], changeCount: Int, sessionID: String
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay) {
            let pasteboard = NSPasteboard.general
            // Only restore if the clipboard is still the one we wrote — the user
            // may have copied something in the meantime.
            guard pasteboard.changeCount == changeCount,
                pasteboard.string(forType: Self.sessionType) == sessionID
            else { return }
            PasteboardSnapshot.restore(saved)
        }
    }
}

enum PasteboardSnapshot {
    static func capture(_ pasteboard: NSPasteboard = .general)
        -> [[NSPasteboard.PasteboardType: Data]]
    {
        (pasteboard.pasteboardItems ?? []).map { item in
            var representation: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    representation[type] = data
                }
            }
            return representation
        }
    }

    static func restore(
        _ saved: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard = .general
    ) {
        pasteboard.clearContents()
        let items = saved.map { representation -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in representation {
                item.setData(data, forType: type)
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}
