import SwiftUI

struct HUDView: View {
    @ObservedObject var viewModel = HUDViewModel.shared
    @State private var idealTextHeight: CGFloat = 30

    private let textColumnWidth: CGFloat = 198 // 280 - 28 hPad - 44 status - 10 spacing
    private let maxTextHeight: CGFloat = 96
    private var isScrollable: Bool { idealTextHeight > maxTextHeight }

    private var displayText: String {
        viewModel.text.isEmpty
            ? (viewModel.state == .listening || viewModel.state == .confirmCancel
                ? localized("hud.listening") : localized("hud.processing"))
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
        HStack(alignment: .top, spacing: 10) {
            // Status Indicator Area
            VStack(spacing: 6) {
                if viewModel.state == .listening {
                    WaveformView(levels: viewModel.levels)
                } else if viewModel.state == .processing || viewModel.state == .refining {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text(viewModel.state == .processing ? localized("hud.processing") : localized("hud.refining"))
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.accentColor)
                        .multilineTextAlignment(.center)
                } else if viewModel.state == .success {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.system(size: 20))
                } else if viewModel.state == .confirmCancel {
                    Image(systemName: "escape")
                        .foregroundColor(.orange)
                        .font(.system(size: 20))
                    Text(localized("hud.cancelConfirm"))
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                        .font(.system(size: 20))
                }
            }
            .frame(width: 44)
            .padding(.top, 2)
            
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        transcriptText
                        Color.clear
                            .frame(height: 1)
                            .id("bottomAnchor")
                    }
                    .padding(.top, isScrollable ? 8 : 0)
                }
                .frame(height: min(max(idealTextHeight, 30), maxTextHeight))
                .mask(
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: isScrollable ? .clear : .black, location: 0),
                            .init(color: .black, location: 0.15),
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
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("bottomAnchor", anchor: .bottom)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .frame(minWidth: 200, maxWidth: 280)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 6)
        .scaleEffect(viewModel.isVisible ? 1.0 : 0.8)
        .opacity(viewModel.isVisible ? 1.0 : 0)
        .frame(width: 320, height: 160)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: viewModel.isVisible)
    }
}
