import AppKit
import Combine
import SwiftUI

/// `NSTabViewController` with `.toolbar` tab style renders the standard macOS
/// preferences window chrome (icon-over-label toolbar tabs centered above the
/// content, selection highlight, ⌘1–⌘4 pane switching), matching Blurt's
/// `Settings` scene.
private final class SettingsTabViewController: NSTabViewController {
    var onSelectionChanged: ((Int) -> Void)?

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSelectionChanged?(selectedTabViewItemIndex)
    }
}

final class SettingsWindowController: NSWindowController {
    private let tabsController = SettingsTabViewController()
    private var paneControllers: [NSHostingController<AnyView>] = []
    private var cancellables = Set<AnyCancellable>()
    private var layoutObservations: [NSKeyValueObservation] = []
    private var hasBeenShown = false
    private var refitLockedUntil = Date.distantPast

    private static let contentWidth: CGFloat = 480
    private static let maxContentHeight: CGFloat = 560
    private static let lastTabDefaultsKey = "settings.lastSelectedTab"

    init() {
        tabsController.tabStyle = .toolbar

        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: tab.view)
            host.title = tab.title
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.icon, accessibilityDescription: tab.title)
            tabsController.addTabViewItem(item)
            paneControllers.append(host)
        }

        let window = NSWindow(contentViewController: tabsController)
        // HIG Settings (macOS): dim minimize and zoom buttons; users open the
        // window with ⌘, and its size hugs each pane's content.
        window.styleMask = [.titled, .closable]
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = SettingsTab.allCases.first?.title ?? "Spk"

        super.init(window: window)

        // HIG Settings (macOS): restore the most recently viewed pane.
        let savedTab = UserDefaults.standard.string(forKey: Self.lastTabDefaultsKey)
        let initialIndex = SettingsTab.allCases.firstIndex { $0.rawValue == savedTab } ?? 0
        tabsController.selectedTabViewItemIndex = initialIndex
        window.title = SettingsTab.allCases[initialIndex].title
        tabsController.onSelectionChanged = { [weak self] index in
            guard let self, index >= 0, index < SettingsTab.allCases.count else { return }
            UserDefaults.standard.set(SettingsTab.allCases[index].rawValue, forKey: Self.lastTabDefaultsKey)
            self.window?.title = SettingsTab.allCases[index].title
            // Lock competing non-animated refits while the tab switch animates.
            // Run after the current run loop turn so NSTabView has swapped in
            // the new pane before measuring its size.
            self.refitLockedUntil = Date().addingTimeInterval(0.35)
            DispatchQueue.main.async {
                self.fitWindow(toTabAt: index, animate: true)
            }
        }

        // When a setting inside the current pane shows/hides rows (e.g. turning
        // on History reveals the audio switch), keep the window hugging content.
        SettingsManager.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, Date() >= self.refitLockedUntil else { return }
                self.fitWindow(toTabAt: self.tabsController.selectedTabViewItemIndex, animate: false)
            }
            .store(in: &cancellables)

        WhisperKitModelManager.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, Date() >= self.refitLockedUntil else { return }
                self.fitWindow(toTabAt: self.tabsController.selectedTabViewItemIndex, animate: false)
            }
            .store(in: &cancellables)

        // Local @State changes (e.g. model dropdown appearing after fetch)
        // invalidate layout too; refit when content height actually changes.
        for host in paneControllers {
            let observation = host.view.observe(\.needsLayout, options: [.new]) { [weak self] _, change in
                guard change.newValue == true else { return }
                DispatchQueue.main.async {
                    guard let self, Date() >= self.refitLockedUntil else { return }
                    self.fitWindow(
                        toTabAt: self.tabsController.selectedTabViewItemIndex, animate: false)
                }
            }
            layoutObservations.append(observation)
        }

        fitWindow(toTabAt: 0, animate: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSettings() {
        guard let window else { return }
        let initialIndex = tabsController.selectedTabViewItemIndex
        fitWindow(toTabAt: initialIndex, animate: false)
        window.title = SettingsTab.allCases[initialIndex].title
        window.makeKeyAndOrderFront(nil)
        window.title = tabsController.tabViewItems[tabsController.selectedTabViewItemIndex].label
        if !hasBeenShown {
            window.center()
            hasBeenShown = true
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func fitWindow(toTabAt index: Int, animate: Bool) {
        guard let window, index >= 0, index < paneControllers.count else { return }

        let host = paneControllers[index]
        let tabWidth = SettingsTab.allCases[index].width
        let fitted = host.sizeThatFits(
            in: CGSize(width: tabWidth, height: CGFloat.greatestFiniteMagnitude))
        let contentHeight = min(Self.maxContentHeight, max(120, fitted.height))

        var newFrame = window.frameRect(
            forContentRect: NSRect(x: 0, y: 0, width: tabWidth, height: contentHeight))
        // Keep the top edge and horizontal center anchored, like System Settings.
        newFrame.origin.x = window.frame.midX - newFrame.width / 2
        newFrame.origin.y = window.frame.maxY - newFrame.height

        window.contentMinSize = NSSize(width: 480, height: 120)
        guard abs(window.frame.width - newFrame.width) > 0.5
            || abs(window.frame.height - newFrame.height) > 0.5
        else { return }

        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(newFrame, display: true)
            }
        } else {
            window.setFrame(newFrame, display: true)
        }
    }
}
