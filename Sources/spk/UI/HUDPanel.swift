import Cocoa
import SwiftUI

class HUDPanel: NSPanel {
    static let shared = HUDPanel()
    
    private var hostingView: NSHostingView<HUDView>?
    
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        
        self.isOpaque = false
        self.backgroundColor = .clear
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.hidesOnDeactivate = false
        self.appearance = NSAppearance(named: .vibrantDark)
        
        setupHostingView()
        positionFrame()
    }
    
    private func setupHostingView() {
        // Pin the hosting view to a dedicated container: assigning it as
        // contentView first and pinning it to self.contentView constrained it
        // to itself, so hosting and the window ended up at different sizes.
        let container = NSView()
        let hosting = NSHostingView(rootView: HUDView())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        
        // Ensure the hosting view itself doesn't have an opaque background
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        
        self.contentView = container
        container.addSubview(hosting)
        self.hostingView = hosting
        
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
    
    func show() {
        positionFrame()
        self.alphaValue = 1
        self.orderFront(nil)
    }

    func hide() {
        self.orderOut(nil)
    }

    /// Fixed-size panel positioned once at the bottom-center of the screen.
    /// The SwiftUI content lays out inside it without resizing the window, so
    /// per-frame resizing via intrinsicContentSize can't make it drift on macOS 26+.
    private func positionFrame() {
        let panelSize = NSSize(width: Self.panelWidth, height: Self.panelHeight)
        guard let screen = NSScreen.main else { return }
        let screenRect = screen.visibleFrame
        let x = (screenRect.width - panelSize.width) / 2 + screenRect.minX
        let y = screenRect.minY + Self.bottomInset
        let newFrame = NSRect(origin: NSPoint(x: x, y: y), size: panelSize)
        if newFrame != self.frame {
            self.setFrame(newFrame, display: true, animate: false)
        }
    }

    static let panelWidth: CGFloat = 460
    static let panelHeight: CGFloat = 126 // 170 minus 2 lines of text (~44pt)
    static let bottomInset: CGFloat = 32
}
