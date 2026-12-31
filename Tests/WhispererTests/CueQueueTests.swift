import AVFoundation
import XCTest
@testable import Whisperer

@MainActor
final class CueQueueTests: XCTestCase {
    func testNewCueQueuesWithoutReplacingActiveCue() {
        let model = AppModel()
        let first = CueCard(sayNow: "First", continuation: [], askNext: "First question?")
        let second = CueCard(sayNow: "Second", continuation: [], askNext: "Second question?")

        model.enqueue(first)
        model.enqueue(second)

        XCTAssertEqual(model.activeCue, first)
        XCTAssertEqual(model.cueQueue, [second])
    }

    func testNextCueRequiresDeliberateAdvance() {
        let model = AppModel()
        let first = CueCard(sayNow: "First", continuation: [], askNext: "First question?")
        let second = CueCard(sayNow: "Second", continuation: [], askNext: "Second question?")
        model.enqueue(first)
        model.enqueue(second)

        model.nextCue()

        XCTAssertEqual(model.activeCue, second)
        XCTAssertTrue(model.cueQueue.isEmpty)
    }

    func testPlaybackCopiesMonoPCMBeforeFrameworkReusesMemory() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let original = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        original.frameLength = 480
        original.floatChannelData![0].initialize(repeating: 0.25, count: 480)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateWithPacketDescriptions(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
            refcon: nil, formatDescription: format.formatDescription, sampleCount: 480,
            presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample), noErr)
        let input = try XCTUnwrap(sample)
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(input, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, bufferList: original.audioBufferList), noErr)
        XCTAssertEqual(CMSampleBufferSetDataReady(input), noErr)
        let copy = try XCTUnwrap(PlaybackOutput.copyPCM(input))
        XCTAssertEqual(copy.frameLength, 480)
        XCTAssertEqual(copy.floatChannelData![0][479], 0.25)
    }

    func testBothSourcesKeepIndependentTurnsAndStopTogether() async {
        let mic = FakeSpeech()
        let mac = FakeSpeech()
        let model = AppModel(service: mic, playback: mac)
        model.source = .both
        model.consentConfirmed = true
        model.startSession()
        for _ in 0..<200 where !model.incomingAudio.isAvailable || !model.microphone.isAvailable { await Task.yield() }
        XCTAssertTrue(mic.running && mac.running)
        mic.continuation?.yield(.init(text: "Start", isFinal: false, audioLevel: 0))
        mac.continuation?.yield(.init(text: "Question", isFinal: false, audioLevel: 0))
        mic.continuation?.yield(.init(text: "Answer", isFinal: true, audioLevel: 0))
        mac.continuation?.yield(.init(text: "Question?", isFinal: true, audioLevel: 0))
        for _ in 0..<200 where model.transcript.filter(\.isFinal).count < 2 { await Task.yield() }
        XCTAssertEqual(model.transcript.count, 2)
        XCTAssertEqual(model.transcript.first { $0.speaker == "Mac audio" }?.text, "Question?")
        XCTAssertEqual(model.transcript.first { $0.speaker == "Microphone" }?.text, "Answer")
        model.togglePause()
        XCTAssertFalse(mic.running || mac.running)
        XCTAssertFalse(model.incomingAudio.isAvailable || model.microphone.isAvailable)
    }

    func testPlaybackOnlyNeverStartsMicrophone() async {
        let mic = FakeSpeech()
        let mac = FakeSpeech()
        let model = AppModel(service: mic, playback: mac)
        model.source = .system
        model.consentConfirmed = true
        model.startSession()
        for _ in 0..<200 where !model.isCapturing { await Task.yield() }
        XCTAssertTrue(mac.running)
        XCTAssertFalse(mic.running)
        mac.continuation?.finish(throwing: PlaybackError.unavailable)
        for _ in 0..<200 where model.status != .paused { await Task.yield() }
        XCTAssertEqual(model.status, .paused)
        XCTAssertNotNil(model.lastError)
        model.stopSession()
    }

    func testConsentAndLateCueCannotStartCapture() {
        let model = AppModel(service: FakeSpeech())
        model.startSession()
        XCTAssertFalse(model.sessionOpen)
        model.stopSession()
        model.enqueue(CueCard(sayNow: "Late", continuation: [], askNext: "Next?"))
        XCTAssertEqual(model.status, .stopped)
        XCTAssertFalse(model.overlayVisible)
        XCTAssertFalse(model.canStart)
    }

    func testPauseAndStopWithPrivacyWarning() async {
        let speech = FakeSpeech()
        let model = AppModel(service: speech)
        model.consentConfirmed = true
        model.startSession()
        XCTAssertFalse(model.isCapturing)
        for _ in 0..<100 where !model.isCapturing { await Task.yield() }
        XCTAssertTrue(model.isCapturing)
        XCTAssertTrue(model.showPrivacyWarning)
        model.togglePause()
        XCTAssertEqual(model.status, .paused)
        XCTAssertFalse(model.microphone.isAvailable)
        model.togglePause()
        model.stopSession()
        await Task.yield()
        XCTAssertFalse(model.consentConfirmed)
        XCTAssertEqual(model.status, .stopped)
        XCTAssertFalse(speech.running)
    }
}

@MainActor
private final class FakeSpeech: Transcribing {
    var running = false
    var continuation: AsyncThrowingStream<TranscriptionUpdate, Error>.Continuation?
    func start() async throws -> AsyncThrowingStream<TranscriptionUpdate, Error> {
        try Task.checkCancellation()
        running = true
        let (stream, output) = AsyncThrowingStream<TranscriptionUpdate, Error>.makeStream()
        continuation = output
        output.yield(.init(text: "", isFinal: false, audioLevel: 0.5))
        return stream
    }
    func stop() {
        running = false
        continuation?.finish()
    }
}
