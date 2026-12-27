import Cocoa
import Carbon.HIToolbox
import CoreGraphics

protocol KeyboardManagerDelegate: AnyObject {
    func triggerPressed(down: Bool)
    func triggerToggled()
    func escapePressed()
}

class KeyboardManager {
    weak var delegate: KeyboardManagerDelegate?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private let fnKeyCode: CGKeyCode = 63
    private let leftCtrlCode: CGKeyCode = 59
    private let leftOptionCode: CGKeyCode = 58
    private let rightOptionCode: CGKeyCode = 61

    var pressedKeys = Set<CGKeyCode>()
    private var hasListenAccessAtTapCreation = false

    init(installEventTap: Bool = true) {
        if installEventTap {
            setupEventTap()
            // Retry when the app activates and when any app activates (the user
            // returns from System Settings after granting a permission), so new
            // grants take effect without a relaunch.
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(retryEventTap),
                name: NSApplication.didBecomeActiveNotification,
                object: nil)
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(retryEventTap),
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil)
        }
    }

    @objc private func retryEventTap() {
        let listen = CGPreflightListenEventAccess()
        if eventTap == nil || (!hasListenAccessAtTapCreation && listen) {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: false)
                eventTap = nil
            }
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
                runLoopSource = nil
            }
            setupEventTap()
        }
    }

    deinit {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
    }

    private func setupEventTap() {
        // Check silently at launch: the pre-permission explanation view in
        // AppDelegate triggers the system prompt on user click per HIG Privacy.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false]
        let isAppTrusted = AXIsProcessTrustedWithOptions(options as CFDictionary)

        let listenAccess = CGPreflightListenEventAccess()
        Diag.log("tap setup trusted=\(isAppTrusted) inputMonitoring=\(listenAccess)")
        if !isAppTrusted {
            NSLog("Spk ERROR: Application is not trusted for Accessibility — event tap will not receive events.")
        }

        let eventMask =
            (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)

        // The app delegate owns this manager for the whole app lifetime, so a
        // non-retaining pointer is safe and lets the tap be recreated cleanly.
        let retained = Unmanaged.passUnretained(self).toOpaque()

        eventTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: { (proxy, type, event, refcon) -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else { return Unmanaged.passRetained(event) }
                let manager = Unmanaged<KeyboardManager>.fromOpaque(refcon).takeUnretainedValue()

                // The system disables a tap it considers unresponsive; re-enable it
                // or the trigger silently dies until relaunch.
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = manager.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passRetained(event)
                }

                if type == .flagsChanged {
                    manager.handleFlagsChanged(event)
                } else if type == .keyDown {
                    manager.handleKeyDown(event)
                }

                return Unmanaged.passRetained(event)
            },
            userInfo: retained
        )

        if let eventTap = eventTap {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            runLoopSource = source
            CGEvent.tapEnable(tap: eventTap, enable: true)
            hasListenAccessAtTapCreation = listenAccess
            NSLog("Spk: keyboard event tap installed.")
        } else {
            NSLog("Spk ERROR: CGEvent.tapCreate failed — check Accessibility permission for this app.")
        }
    }
    
    // Internal for testability
    func handleFlagsChanged(_ event: CGEvent) {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let settings = SettingsManager.shared

        // Match chosen key
        let isMatch: Bool
        let isPressedFromFlags: Bool?

        switch settings.triggerKey {
        case "Fn":
            isMatch = keyCode == fnKeyCode
            isPressedFromFlags = flags.rawValue & 0x800000 != 0
        case "Left Ctrl":
            isMatch = keyCode == leftCtrlCode
            isPressedFromFlags = flags.contains(.maskControl)
        case "Left Option":
            isMatch = keyCode == leftOptionCode
            isPressedFromFlags = flags.contains(.maskAlternate)
        case "Right Option":
            isMatch = keyCode == rightOptionCode
            isPressedFromFlags = nil // Cannot distinguish L/R Option from flags alone
        default:
            return
        }

        guard isMatch else { return }

        let wasPressed = pressedKeys.contains(keyCode)

        // For Option keys (L/R), macOS flagsChanged event itself indicates a state toggle
        // because we cannot distinguish them via flags. For Fn and Ctrl, we can trust flags.
        let isPressed: Bool
        if let isPressedFromFlags = isPressedFromFlags {
            isPressed = isPressedFromFlags
            guard isPressed != wasPressed else { return }
        } else {
            isPressed = !wasPressed
        }

        if isPressed {
            pressedKeys.insert(keyCode)
        } else {
            pressedKeys.remove(keyCode)
        }

        if settings.isHoldToSpeak {
            delegate?.triggerPressed(down: isPressed)
        } else if isPressed {
            NSLog("Spk: trigger key detected (toggle mode).")
            delegate?.triggerToggled()
        }
    }

    // Internal for testability
    func handleKeyDown(_ event: CGEvent) {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        guard keyCode == UInt16(kVK_Escape) else { return }
        // Observed at the HID tap so it works in every app (and our own
        // windows) on macOS 26+, where global NSEvent key monitors are
        // unreliable. The event is still passed on untouched.
        Diag.log("escape keyDown")
        delegate?.escapePressed()
    }
}
