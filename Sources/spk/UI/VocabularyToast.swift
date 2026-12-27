import AppKit
import SwiftUI

private final class ToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Non-activating dark capsule shown after a manual correction is learned:
/// green checkmark + "已记住 X" + inline "撤销" button. Stays for 8 seconds
/// (pausing while hovered) and never steals keyboard focus. Positioned at the
/// top-right of the screen so it never overlaps the bottom-center dictation HUD.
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
        // Group linked events (e.g. a rule and a vocabulary term from the same
        // correction) under one label so Undo rolls them back together.
        var order: [String] = []
        var grouped: [String: [LearningEvent]] = [:]
        for (event, label) in learned {
            if grouped[label] == nil { order.append(label) }
            grouped[label, default: []].append(event)
        }
        let groups = order.map { (label: $0, events: grouped[$0] ?? []) }
        showLearnedGroups(groups)
    }

    func showLearnedGroups(_ groups: [(label: String, events: [LearningEvent])]) {
        let nonEmpty = groups.filter { !$0.events.isEmpty }
        guard !nonEmpty.isEmpty else { return }
        let title: String
        if nonEmpty.count == 1 {
            title = String(format: localized("toast.remembered"), nonEmpty[0].label)
        } else {
            title = String(format: localized("toast.rememberedBatch"), nonEmpty[0].label, nonEmpty.count)
        }
        let allEvents = nonEmpty.flatMap(\.events)
        showToast(title: title, events: allEvents)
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
        let controller = NSHostingController(rootView: ToastRootView(model: model))
        let proposed = CGSize(width: 520, height: 100)
        let size = controller.sizeThatFits(in: proposed)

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

        p.contentViewController = controller
        if let screen = NSScreen.main {
            let rect = screen.visibleFrame
            // Top-right corner below the menu bar: never overlaps the bottom
            // dictation HUD and does not cover centered text input.
            let x = rect.maxX - size.width - 20
            let y = rect.maxY - size.height - 14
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
                            .font(SpkType.toastCaption)
                        Text(localized("toast.undone"))
                            .font(Font.body.weight(.medium))
                    }
                    .foregroundStyle(Color(nsColor: SpkHUDPalette.textSecondary))
                    .fixedSize()
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(SpkType.toastCaption.weight(.semibold))
                            .foregroundStyle(Color(nsColor: SpkHUDPalette.accent))
                            .fixedSize()

                        Text(model.title)
                            .font(SpkType.toastTitle)
                            .foregroundStyle(Color(nsColor: SpkHUDPalette.textPrimary))
                            .lineLimit(1)
                            .frame(maxWidth: 340, alignment: .leading)

                        Button(action: { model.onUndo() }) {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(SpkType.toastCaption)
                                Text(localized("toast.undo"))
                                    .font(SpkType.toastAction.weight(.medium))
                            }
                            .foregroundStyle(Color(nsColor: SpkHUDPalette.textPrimary))
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .frame(minHeight: Contrast.minTargetSize)
                            .background(
                                Color(
                                    nsColor: SpkHUDPalette.toastUndoBackground(
                                        hover: isHoveringButton)),
                                in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .onHover { hovering in isHoveringButton = hovering }
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Capsule().fill(Color(nsColor: SpkHUDPalette.toastSurface)))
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
