import SwiftUI

struct HUDView: View {
    @ObservedObject var viewModel = HUDViewModel.shared
    @State private var idealTextHeight: CGFloat = 24

    // Viewport fits the capsule minus outer padding (20) and capsule pad (24).
    private let textColumnWidth: CGFloat = 332
    private let textViewportHeight: CGFloat = HUDPanel.panelHeight - 44
    private var isScrollable: Bool { idealTextHeight > textViewportHeight }

    private var displayText: String {
        viewModel.text.isEmpty
            ? (viewModel.state == .listening ? localized("hud.listening") : localized("hud.processing"))
            : viewModel.text
    }

    private var transcriptText: some View {
        Text(displayText)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .lineSpacing(4)
            .multilineTextAlignment(.leading)
            .foregroundColor(viewModel.text.isEmpty ? .secondary : .primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id("textContent")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Status Indicator Area (vertically centered with the text)
            VStack(spacing: 4) {
                if viewModel.state == .listening {
                    WaveformView(levels: viewModel.levels)
                } else if viewModel.state == .processing || viewModel.state == .refining {
                    ProgressView()
                        .scaleEffect(0.8)
                } else if viewModel.state == .success {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.system(size: 24))
                } else if viewModel.state == .confirmCancel {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                        .font(.system(size: 26))
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                        .font(.system(size: 24))
                }
            }
            .frame(width: 44)

            if viewModel.state == .confirmCancel {
                // Large, high-contrast first-Esc warning — readable at a glance.
                Text(localized("hud.cancelConfirm"))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundColor(.orange)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            transcriptText
                            Color.clear
                                .frame(height: 1)
                                .id("bottomAnchor")
                        }
                        .frame(minHeight: textViewportHeight, alignment: .center)
                    }
                    .frame(height: textViewportHeight)
                    .mask(
                        LinearGradient(
                            gradient: Gradient(stops: [
                                .init(color: isScrollable ? .clear : .black, location: 0),
                                .init(color: .black, location: 0.16),
                                .init(color: .black, location: 1.0)
                            ]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .background(
                        transcriptText
                            .frame(width: textColumnWidth)
                            .hidden()
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
                                idealTextHeight = h
                            }
                    )
                    .onChange(of: viewModel.text) {
                        // Follow the bottom line directly on every partial update.
                        proxy.scrollTo("bottomAnchor", anchor: .bottom)
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 6)
        .scaleEffect(viewModel.isVisible ? 1.0 : 0.8)
        .opacity(viewModel.isVisible ? 1.0 : 0)
        .padding(10)
        .frame(width: HUDPanel.panelWidth, height: HUDPanel.panelHeight)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: viewModel.isVisible)
    }
}
