import AVFoundation
import Foundation
import Speech

struct TranscriptionUpdate: Sendable {
    let text: String
    let isFinal: Bool
    let audioLevel: Double
}

enum TranscriptionError: LocalizedError {
    case speechPermissionDenied
    case microphonePermissionDenied
    case recognizerUnavailable
    case microphoneUnavailable

    var errorDescription: String? {
        switch self {
        case .speechPermissionDenied:
            "Speech recognition access is denied. Enable it in System Settings → Privacy & Security → Speech Recognition."
        case .microphonePermissionDenied:
            "Microphone access is denied. Enable it in System Settings → Privacy & Security → Microphone."
        case .recognizerUnavailable:
            "Speech recognition is temporarily unavailable."
        case .microphoneUnavailable:
            "The selected microphone is unavailable."
        }
    }
}

@MainActor
protocol Transcribing: AnyObject {
    func start() async throws -> AsyncThrowingStream<TranscriptionUpdate, Error>
    func stop()
}

@MainActor
final class SpeechTranscriptionService: Transcribing {
    private let playback: SystemAudioCapture?
    init(systemAudio: Bool = false) {
        playback = systemAudio ? SystemAudioCapture() : nil
    }
    private let microphone = MicrophoneCaptureService()
    private var pump: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var lastFrame = ContinuousClock.now
    private var generation = UUID()
    private var attempts = 0
    private var recognizer: SFSpeechRecognizer?
    private let permissions = CapturePermissions()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var continuation: AsyncThrowingStream<TranscriptionUpdate, Error>.Continuation?

    func start() async throws -> AsyncThrowingStream<TranscriptionUpdate, Error> {
        stop()

        if playback == nil, await permissions.requestMicrophone() != .authorized {
            throw TranscriptionError.microphonePermissionDenied
        }
        try Task.checkCancellation()
        guard await Self.requestSpeechAuthorization() == .authorized else {
            throw TranscriptionError.speechPermissionDenied
        }
        try Task.checkCancellation()
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable else {
            throw TranscriptionError.recognizerUnavailable
        }

        let frames: AsyncStream<AudioFrame>
        if let playback { frames = try await playback.start() }
        else { frames = try await microphone.start() }
        try Task.checkCancellation()
        self.recognizer = recognizer
        let (stream, output) = AsyncThrowingStream<TranscriptionUpdate, Error>.makeStream()
        continuation = output
        attempts = 0
        beginRecognition()
        lastFrame = .now
        pump = Task { [weak self] in
            for await frame in frames {
                guard !Task.isCancelled, let self else { return }
                lastFrame = .now
                recognitionRequest?.append(frame.buffer)
                output.yield(.init(text: "", isFinal: false, audioLevel: frame.buffer.normalizedLevel))
            }
            if !Task.isCancelled { output.finish(throwing: PlaybackError.unavailable) }
        }
        if playback != nil { return stream }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                if lastFrame.duration(to: .now) > .seconds(5) {
                    output.finish(throwing: TranscriptionError.microphoneUnavailable)
                    stop()
                    return
                }
            }
        }
        return stream
    }

    private func beginRecognition() {
        guard let recognizer else { return }
        let token = UUID()
        generation = token
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        recognitionRequest = request
        recognitionTask = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            Task { @MainActor [weak self] in
                guard let self, generation == token else { return }
                if !text.isEmpty {
                    attempts = 0
                    continuation?.yield(.init(text: text, isFinal: final, audioLevel: 0))
                }
                if final {
                    beginRecognition()
                } else if let error {
                    attempts += 1
                    if attempts <= 2 && text.isEmpty {
                        beginRecognition()
                    } else {
                        continuation?.finish(throwing: error)
                        stop()
                    }
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        pump?.cancel()
        pump = nil
        watchdog?.cancel()
        watchdog = nil
        playback?.stop()
        microphone.stop()
        recognizer = nil
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        continuation?.finish()
        recognitionRequest = nil
        recognitionTask = nil
        continuation = nil
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }
}

private extension AVAudioPCMBuffer {
    var normalizedLevel: Double {
        guard let channels = floatChannelData, frameLength > 0 else { return 0 }
        let samples = channels[0]
        var sum: Float = 0
        for index in 0..<Int(frameLength) {
            sum += samples[index] * samples[index]
        }
        let rms = sqrt(sum / Float(frameLength))
        let decibels = 20 * log10(max(rms, 0.000_01))
        return min(1, max(0, Double((decibels + 60) / 60)))
    }
}
