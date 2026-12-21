import Foundation

/// Thin adapter between the coordinator and the SwiftUI HUD + panel.
class HUDController: HUDControlling {
    static let shared = HUDController()

    private var hideWorkItem: DispatchWorkItem?

    private init() {
        // Build the panel up front so its SwiftUI content has already been laid
        // out the first time show() sizes and orders the window.
        _ = HUDPanel.shared
    }

    func show() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        HUDViewModel.shared.reset()
        HUDViewModel.shared.isVisible = true
        HUDPanel.shared.show()
    }

    func hide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        HUDViewModel.shared.isVisible = false
        HUDPanel.shared.hide()
    }

    func hide(after delay: TimeInterval) {
        hideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in self?.hide() }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func setPhase(_ phase: HUDState) {
        HUDViewModel.shared.state = phase
    }

    func setText(_ text: String) {
        HUDViewModel.shared.text = text
    }

    func setLevels(_ levels: [Float]) {
        HUDViewModel.shared.levels = levels
    }
}
