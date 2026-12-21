import Accelerate
import AVFoundation
import Foundation

/// Splits an audio buffer into 9 log-spaced frequency bands (80 Hz ... 8 kHz)
/// on the audio thread using Accelerate's real-to-complex DFT. Vowels light up
/// the lower and middle bars while consonants and sibilance light up the upper
/// ones, so the waveform follows the actual voice instead of one RMS number.
final class AudioSpectrum {
    static let bandCount = 9

    private static let bandEdges: [Float] = [
        80, 140, 250, 450, 800, 1_400, 2_400, 4_000, 6_000, 8_000,
    ]

    /// Speech power drops roughly 6 dB per octave; gently compensate so
    /// high-frequency consonants are as visible as low-frequency vowels.
    private static let bandGains: [Float] = [
        1.8, 2.2, 2.5, 3.0, 4.0, 5.5, 8.0, 11.0, 16.0,
    ]

    private let fftSize = 1024
    private let transform: vDSP.DiscreteFourierTransform<Float>
    private let window: [Float]
    private let sampleRate: Double

    init?(sampleRate: Double) {
        guard sampleRate > 0,
            let transform = try? vDSP.DiscreteFourierTransform(
                previous: nil,
                count: fftSize,
                direction: .forward,
                transformType: .complexComplex,
                ofType: Float.self
            )
        else { return nil }
        self.sampleRate = sampleRate
        self.transform = transform
        var w = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&w, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.window = w
    }

    func analyze(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return Array(repeating: 0, count: Self.bandCount)
        }

        let available = Int(buffer.frameLength)
        let count = min(fftSize, available)
        let pad = fftSize - count
        var windowed = [Float](repeating: 0, count: fftSize)

        window.withUnsafeBufferPointer { wBuf in
            windowed.withUnsafeMutableBufferPointer { dst in
                vDSP_vmul(
                    channel + (available - count), 1,
                    wBuf.baseAddress! + pad, 1,
                    dst.baseAddress! + pad, 1,
                    vDSP_Length(count)
                )
            }
        }

        let zeros = [Float](repeating: 0, count: fftSize)
        let (outReal, outImag) = transform.transform(real: windowed, imaginary: zeros)
        let outputCount = outReal.count

        var magnitudes = [Float](repeating: 0, count: outputCount)
        for i in 0..<outputCount {
            magnitudes[i] = sqrt(outReal[i] * outReal[i] + outImag[i] * outImag[i])
        }

        return Self.bandLevels(
            fromMagnitudes: magnitudes,
            binWidth: Float(sampleRate) / Float(fftSize)
        )
    }

    static func bandLevels(fromMagnitudes magnitudes: [Float], binWidth: Float) -> [Float] {
        guard binWidth > 0, !magnitudes.isEmpty else {
            return Array(repeating: 0, count: bandCount)
        }
        // Full-scale real sine of amplitude A produces magnitude A * N / 2 at
        // its bin, attenuated by the Hann window's coherent gain (0.5) -> N / 4.
        let normalizer = Float(magnitudes.count - 1) * 0.5

        return (0..<bandCount).map { band in
            let lo = max(0, Int(bandEdges[band] / binWidth))
            let hi = min(magnitudes.count - 1, max(lo, Int(bandEdges[band + 1] / binWidth)))
            guard lo <= hi else { return 0 }

            let sumSquares = magnitudes[lo...hi].reduce(Float(0)) { $0 + $1 * $1 }
            let rms = sqrt(sumSquares / Float(hi - lo + 1)) / normalizer
            return min(1, max(0, rms * bandGains[band]))
        }
    }
}
