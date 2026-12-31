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
