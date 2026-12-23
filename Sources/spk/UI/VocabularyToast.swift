import AppKit
import SwiftUI

private final class ToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Non-activating dark capsule shown after a manual correction is learned:
/// green checkmark + "已记住 X" + inline "撤销" button. Stays for 8 seconds
/// (pausing while hovered) and never steals keyboard focus.
final class VocabularyToastController {
    static let shared = VocabularyToastController()

    private var panel: ToastPanel?
    private var workItem: DispatchWorkItem?
    private var expiresAt = Date.distantPast
    private var remainingWhenPaused: TimeInterval?
    private var events: [LearningEvent] = []
    private var isUndone = false
    private var model = ToastModel()

    private init() {}

    func showLearned(_ learned: [(LearningEvent, String)]) {
        guard !learned.isEmpty else { return }
        events = learned.map(\.0)
        isUndone = false

        let title: String
        if learned.count == 1 {
            title = String(format: localized("toast.remembered"), learned[0].1)
        } else {
            title = String(format: localized("toast.rememberedBatch"), learned[0].1, learned.count)
        }
        showToast(title: title, events: learned.map(\.0))
    }

    func showToast(title: String, events learnedEvents: [LearningEvent]) {
        guard !learnedEvents.isEmpty else { return }
        events = learnedEvents
        isUndone = false

        model.title = title
        model.isUndone = false
        model.onUndo = { [weak self] in self?.performUndo() }

        present()
        scheduleDismiss(after: 8.0)
    }

    private func performUndo() {
        guard !isUndone else { return }
        isUndone = true
        for event in events {
            DictionaryStore.shared.undo(learningEventID: event.id)
        }
        workItem?.cancel()
        model.isUndone = true
        scheduleDismiss(after: 1.4)
    }

    private func present() {
        let view = ToastRootView(model: model)
        let hostingView = NSHostingView(rootView: view)
        let size = hostingView.fittingSize

        let p: ToastPanel
        if let existing = panel {
            p = existing
        } else {
            p = ToastPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .floating
            p.hasShadow = true
            p.ignoresMouseEvents = false
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = p
        }

        hostingView.frame = NSRect(origin: .zero, size: size)
        p.contentView = hostingView

        if let screen = NSScreen.main {
            let rect = screen.visibleFrame
            let x = rect.midX - size.width / 2
            let y = rect.minY + 96
            p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        }
        p.alphaValue = 1
        p.orderFrontRegardless()
    }

    private func scheduleDismiss(after delay: TimeInterval) {
        workItem?.cancel()
        remainingWhenPaused = nil
        expiresAt = Date().addingTimeInterval(delay)
        let item = DispatchWorkItem { [weak self] in self?.dismiss() }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func pauseForHover() {
        guard panel?.isVisible == true else { return }
        workItem?.cancel()
        workItem = nil
        remainingWhenPaused = max(0.2, expiresAt.timeIntervalSinceNow)
    }

    private func resumeFromHover() {
        guard let remaining = remainingWhenPaused, panel?.isVisible == true else { return }
        remainingWhenPaused = nil
        scheduleDismiss(after: remaining)
    }

    private func dismiss() {
        workItem?.cancel()
        workItem = nil
        guard let p = panel else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: { [weak p] in
            p?.orderOut(nil)
            p?.alphaValue = 1
        })
    }

    private final class ToastModel: ObservableObject {
        @Published var title: String = ""
        @Published var isUndone: Bool = false
        var onUndo: () -> Void = {}
    }

    private struct ToastRootView: View {
        @ObservedObject var model: ToastModel
        @State private var isHoveringToast = false
        @State private var isHoveringButton = false

        var body: some View {
            Group {
                if model.isUndone {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .medium))
                        Text(localized("toast.undone"))
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.8))
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(red: 0x67 / 255, green: 0xAD / 255, blue: 0x82 / 255))

                        Text(model.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)

                        Button(action: { model.onUndo() }) {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 12, weight: .medium))
                                Text(localized("toast.undo"))
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                Color.white.opacity(isHoveringButton ? 0.24 : 0.14),
                                in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in isHoveringButton = hovering }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Capsule().fill(Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x14 / 255)))
            .padding(12)
            .contentShape(Capsule())
            .onHover { hovering in
                guard hovering != isHoveringToast else { return }
                isHoveringToast = hovering
                if hovering {
                    VocabularyToastController.shared.pauseForHover()
                } else {
                    VocabularyToastController.shared.resumeFromHover()
                }
            }
        }

    }
}
