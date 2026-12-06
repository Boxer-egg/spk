import AVFoundation
import XCTest

@testable import Spk

final class AudioBufferRelayTests: XCTestCase {
    private func makeBuffer(frames: AVAudioFrameCount = 1024) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        return buffer
    }

    func testBuffersReceivedBeforeAttachAreFlushedInOrder() {
        let relay = AudioBufferRelay()
        let first = makeBuffer()
        let second = makeBuffer()

        relay.receive(first)
        relay.receive(second)

        var flushed: [AVAudioPCMBuffer] = []
        relay.attach { flushed.append($0) }

        XCTAssertEqual(flushed.count, 2)
        XCTAssertTrue(flushed[0] === first)
        XCTAssertTrue(flushed[1] === second)
    }

    func testBuffersAfterAttachGoStraightToSink() {
        let relay = AudioBufferRelay()
        var received: [AVAudioPCMBuffer] = []
        relay.attach { received.append($0) }

        let buffer = makeBuffer()
        relay.receive(buffer)

        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received[0] === buffer)
    }

    func testPendingIsCappedSoAnUnreadyProviderCannotGrowItForever() {
        let relay = AudioBufferRelay()
        for _ in 0..<300 {
            relay.receive(makeBuffer())
        }

        var count = 0
        relay.attach { _ in count += 1 }

        XCTAssertEqual(count, 250)
    }

    func testResetDropsBufferedAudioAndSink() {
        let relay = AudioBufferRelay()
        relay.receive(makeBuffer())
        relay.reset()

        var flushed = 0
        relay.attach { _ in flushed += 1 }
        XCTAssertEqual(flushed, 0)

        // A stale sink from the previous take must not keep receiving.
        relay.attach { _ in flushed += 1 }
        relay.reset()
        relay.receive(makeBuffer())
        XCTAssertEqual(flushed, 0)
    }
}
