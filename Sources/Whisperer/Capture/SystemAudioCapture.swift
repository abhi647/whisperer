import AVFoundation
import ScreenCaptureKit

enum CaptureSource: String, CaseIterable {
    case microphone = "Microphone"
    case system = "Mac audio"
    case both = "Both"
}

enum PlaybackError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        "Mac audio stopped. Check System Settings → Privacy & Security → Screen & System Audio Recording, then resume."
    }
}

// Only subscribe to audio. Copy the samples before ScreenCaptureKit reuses them.
final class PlaybackOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let output: AsyncStream<AudioFrame>.Continuation

    init(_ output: AsyncStream<AudioFrame>.Continuation) {
        self.output = output
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        output.finish()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .audio, let buffer = Self.copyPCM(sample) else { return }
        output.yield(AudioFrame(buffer: buffer, capturedAt: .now))
    }

    static func copyPCM(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard sample.isValid, sample.dataReadiness == .ready, sample.numSamples > 0,
              let description = sample.formatDescription, description.mediaType == .audio else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard format.channelCount == 1, format.commonFormat == .pcmFormatFloat32,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(sample.numSamples))
        else { return nil }
        buffer.frameLength = buffer.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0,
            frameCount: Int32(sample.numSamples), into: buffer.mutableAudioBufferList) == noErr
        else { return nil }
        return buffer
    }
}

@MainActor
final class SystemAudioCapture {
    private var stream: SCStream?
    private var sink: PlaybackOutput?

    func start() async throws -> AsyncStream<AudioFrame> {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first else { throw PlaybackError.unavailable }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let (frames, continuation) = AsyncStream<AudioFrame>.makeStream(bufferingPolicy: .bufferingNewest(64))
        let sink = PlaybackOutput(continuation)
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: DispatchQueue(label: "Whisperer.playback"))
        self.sink = sink
        self.stream = stream
        do {
            try await stream.startCapture()
            try Task.checkCancellation()
            return frames
        } catch {
            continuation.finish()
            try? await stream.stopCapture()
            if self.stream === stream { self.stream = nil; self.sink = nil }
            throw error
        }
    }

    func stop() {
        sink?.output.finish()
        sink = nil
        if let stream { stream.stopCapture(completionHandler: nil) }
        stream = nil
    }
}
