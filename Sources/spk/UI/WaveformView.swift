import SwiftUI

/// Live 9-band voice meter. Each bar tracks its own frequency band with a
/// fast-attack / slow-release envelope, plus a gentle traveling breath when
/// quiet — instead of 5 dots bouncing up and down in unison.
struct WaveformView: View {
    var levels: [Float]

    @State private var bars: [CGFloat] = Array(repeating: 0.08, count: AudioSpectrum.bandCount)
    @State private var phase: Double = 0

    private let barCount = AudioSpectrum.bandCount

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            HStack(spacing: 2.5) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(Color.accentColor)
                        .frame(width: 2.5, height: 3 + bars[index] * 25)
                }
            }
            .frame(width: 44, height: 30)
            .onChange(of: context.date) {
                tick()
            }
        }
        .accessibilityHidden(true)
    }

    private func tick() {
        phase += 1.0 / 30.0
        let targets = (0..<barCount).map { i -> CGFloat in
            guard i < levels.count else { return 0 }
            return CGFloat(min(1, max(0, levels[i])))
        }
        let mean = targets.reduce(0, +) / CGFloat(barCount)
        let quiet = 1 - min(1, mean * 3.5)

        for i in 0..<barCount {
            let t = targets[i]
            let rate: CGFloat = t > bars[i] ? 0.5 : 0.14
            let smoothed = bars[i] + (t - bars[i]) * rate
            let breath = quiet * (0.08 + 0.05 * sin(phase * 2.6 + Double(i) * 0.65))
            bars[i] = max(smoothed, breath)
        }
    }
}
