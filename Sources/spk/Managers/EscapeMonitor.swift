import AppKit
import Carbon.HIToolbox

/// Observes only — Escape still reaches whatever app the user is in, so
/// dismissing a menu or a dialog keeps working.
class EscapeMonitor {
    var onEscape: (() -> Void)?

    private var monitors: [Any] = []

    func start() {
        stop()

        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { event in
            guard event.keyCode == UInt16(kVK_Escape) else { return }
            DispatchQueue.main.async { EscapeMonitor.current?.onEscape?() }
        }) {
            monitors.append(global)
        }

        // The global monitor is skipped for our own windows (the settings
        // window, say), so listen locally as well and still pass the event on.
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            DispatchQueue.main.async { EscapeMonitor.current?.onEscape?() }
            return event
        }) {
            monitors.append(local)
        }

        EscapeMonitor.current = self
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        if EscapeMonitor.current === self { EscapeMonitor.current = nil }
    }

    private static weak var current: EscapeMonitor?
}
