import SwiftUI

/// Live 9-band voice meter driven purely by microphone input. Bar height is a
/// perceptual mapping of each band's level (no autonomous idle sine animation),
/// so louder speech visibly lifts bars and silence drops them flat.
struct WaveformView: View {
    var levels: [Float]

    @State private var bars: [CGFloat] = Array(repeating: 0, count: AudioSpectrum.bandCount)

    private let barCount = AudioSpectrum.bandCount

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            HStack(spacing: 1.8) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: SpkHUDPalette.accent))
                        .frame(width: 3, height: 3 + bars[index] * 37)
                }
            }
            .frame(width: 44, height: 42)
            .onChange(of: context.date) {
                tick()
            }
        }
        .accessibilityHidden(true)
    }

    private func tick() {
        for i in 0..<barCount {
            guard i < levels.count else {
                bars[i] = max(0, bars[i] - 0.25)
                continue
            }
            let raw = CGFloat(min(1, max(0, levels[i])))
            // Voice spectral levels sit around 0.03–0.25: apply makeup gain and
            // a soft power curve so both quiet and loud speech move bars clearly.
            let target = pow(min(1, raw * 3.4), 0.62)
            let rate: CGFloat = target > bars[i] ? 0.6 : 0.3
            bars[i] = bars[i] + (target - bars[i]) * rate
            if bars[i] < 0.004 { bars[i] = 0 }
        }
    }
}
