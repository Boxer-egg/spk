import AVFoundation
import XCTest

@testable import Spk

final class AudioSpectrumTests: XCTestCase {
    private func sineBuffer(frequency: Double, sampleRate: Double = 48_000, amplitude: Float = 0.8)
        -> AVAudioPCMBuffer
    {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let frames: AVAudioFrameCount = 2048
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        for i in 0..<Int(frames) {
            data[i] = amplitude * Float(sin(2 * .pi * frequency * Double(i) / sampleRate))
        }
        return buffer
    }

    private func loudestBand(_ levels: [Float]) -> Int {
        levels.enumerated().max(by: { $0.element < $1.element })!.offset
    }

    func testSilenceProducesZeroLevels() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
        buffer.frameLength = 1024

        let spectrum = AudioSpectrum(sampleRate: 48_000)!
        let levels = spectrum.analyze(buffer)

        XCTAssertEqual(levels.count, AudioSpectrum.bandCount)
        XCTAssertTrue(levels.allSatisfy { $0 == 0 })
    }

    func testLowMidAndHighTonesLightUpTheirOwnBands() {
        let spectrum = AudioSpectrum(sampleRate: 48_000)!

        // ~180 Hz -> band 1 (140-250 Hz)
        let low = spectrum.analyze(sineBuffer(frequency: 180))
        XCTAssertEqual(loudestBand(low), 1)
        XCTAssertGreaterThan(low[1], 0.5)

        // ~1,000 Hz -> band 4 (800-1400 Hz)
        let mid = spectrum.analyze(sineBuffer(frequency: 1_000))
        XCTAssertEqual(loudestBand(mid), 4)
        XCTAssertGreaterThan(mid[4], 0.5)

        // ~4,800 Hz -> band 7 (4000-6000 Hz)
        let high = spectrum.analyze(sineBuffer(frequency: 4_800))
        XCTAssertEqual(loudestBand(high), 7)
        XCTAssertGreaterThan(high[7], 0.3)
    }

    func testShortBufferIsZeroPaddedWithoutCrashing() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256)!
        buffer.frameLength = 256
        let data = buffer.floatChannelData![0]
        for i in 0..<256 { data[i] = Float(sin(2 * .pi * 300 * Double(i) / 16_000)) * 0.8 }

        let spectrum = AudioSpectrum(sampleRate: 16_000)!
        let levels = spectrum.analyze(buffer)

        XCTAssertEqual(levels.count, AudioSpectrum.bandCount)
        XCTAssertEqual(loudestBand(levels), 2)  // 250-450 Hz
        XCTAssertTrue(levels.allSatisfy { $0 >= 0 && $0 <= 1 })
    }
}
