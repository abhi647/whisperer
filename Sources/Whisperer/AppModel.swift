import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status: SessionStatus = .idle
    @Published var activeCue: CueCard?
    @Published var cueQueue: [CueCard] = []
    @Published var transcript: [TranscriptTurn] = []
    @Published var selectedScope: KnowledgeScope = .general
    @Published var customerName = "Unmatched meeting"
    @Published var consentConfirmed = false
    @Published var overlayVisible = false {
        didSet { if !overlayVisible { revealed = false } }
    }
    @Published var revealed = false
    @Published var shortcutAvailable = false

    func importMeeting() {
        guard !sessionOpen, transcript.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .json] + ["vtt", "srt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url, !sessionOpen, transcript.isEmpty else { return }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 5_000_001) ?? Data()
            transcript = try MeetingImport.parse(data, extension: url.pathExtension.lowercased())
            status = .stopped
            consentConfirmed = false
            lastError = nil
        } catch { lastError = "Import failed. Choose a transcript under 5 MB in TXT, VTT, SRT or Fathom JSON format." }
    }
    @Published var focusMode = false
    @Published var expanded = false
    @Published var showPrivacyWarning = true
    @Published var automaticCues = false
    @Published private(set) var generating = false
    @Published var source: CaptureSource = .microphone
    @Published var incomingAudio = AudioChannel(name: "Mac audio", level: 0, isAvailable: false)
    @Published var microphone = AudioChannel(name: "Mac microphone", level: 0, isAvailable: false)
    @Published var lastError: String?
    @Published var anthropicKeyInput = ""
    @Published private(set) var hasAnthropicKey = false
    @Published private(set) var sessionStartedAt: Date?
    @Published private(set) var sessionEndedAt: Date?

    private let transcriptionService: any Transcribing
    private var cueTask: Task<Void, Never>?
    private let keychain = KeychainStore()
    private var microphoneTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private let playbackService: any Transcribing
    private var partialIDs: [CaptureSource: UUID] = [:]

    init(service: any Transcribing = SpeechTranscriptionService(),
         playback: any Transcribing = SpeechTranscriptionService(systemAudio: true)) {
        playbackService = playback
        transcriptionService = service
        hasAnthropicKey = ((try? keychain.value(for: .anthropicAPIKey)) ?? nil)?.isEmpty == false
    }

    var canStart: Bool { consentConfirmed && !sessionOpen && transcript.isEmpty }
    var sessionOpen: Bool { isCapturing || status == .preparing || status == .paused }
    var queueCount: Int { cueQueue.count }
    var isCapturing: Bool { status == .listening }

    func startSession() {
        guard consentConfirmed else {
            lastError = "Confirm your responsibility for meeting consent before capture starts."
            return
        }
        guard canStart else { return }
        lastError = nil
        sessionStartedAt = .now
        sessionEndedAt = nil
        overlayVisible = false
        startCapture()
    }

    func stopSession() {
        suspendCapture()
        consentConfirmed = false
        automaticCues = false
        overlayVisible = false
        sessionEndedAt = .now
        status = .stopped
    }

    private func suspendCapture() {
        revealed = false
        cueTask?.cancel()
        cueTask = nil
        generating = false
        partialIDs.removeAll()
        microphone.isAvailable = false
        microphoneTask?.cancel()
        microphoneTask = nil
        playbackTask?.cancel()
        playbackTask = nil
        playbackService.stop()
        incomingAudio.isAvailable = false
        transcriptionService.stop()
        incomingAudio.level = 0
        microphone.level = 0
    }

    func formattedDuration(at date: Date = .now) -> String {
        guard let sessionStartedAt else { return "00:00" }
        let end = sessionEndedAt ?? date
        let seconds = max(0, Int(end.timeIntervalSince(sessionStartedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func copyTranscript() {
        guard !transcript.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcriptText, forType: .string)
    }

    func exportTranscript(markdown: Bool = false) {
        guard !transcript.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "Export transcript"
        panel.nameFieldStringValue = "\(sanitizedCustomerName)-transcript.\(markdown ? "md" : "txt")"
        panel.allowedContentTypes = [markdown ? (UTType(filenameExtension: "md") ?? .plainText) : .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let contents = markdown ? "# Meeting transcript\n\n" + transcript.map { "**\($0.speaker)**\n\n    " + $0.text.replacingOccurrences(of: "\n", with: "\n    ") }.joined(separator: "\n\n") : transcriptText
            try contents.write(to: url, atomically: true, encoding: .utf8)
            lastError = nil
        } catch {
            lastError = "The transcript could not be exported: \(error.localizedDescription)"
        }
    }

    func clearSession() {
        stopSession()
        transcript.removeAll()
        cueQueue.removeAll()
        activeCue = nil
        partialIDs.removeAll()
        sessionStartedAt = nil
        sessionEndedAt = nil
        consentConfirmed = false
        lastError = nil
        status = .idle
    }

    func togglePause() {
        if status == .paused && consentConfirmed {
            startCapture()
        } else if isCapturing || status == .preparing {
            suspendCapture()
            status = .paused
        }
    }

    func enqueue(_ cue: CueCard) {
        if activeCue == nil {
            activeCue = cue
        } else {
            cueQueue.append(cue)
        }
        if cueQueue.count > 10 { cueQueue.removeFirst() }
    }

    func nextCue() {
        guard !cueQueue.isEmpty else { return }
        activeCue = cueQueue.removeFirst()
        expanded = false
    }

    func markIncorrect() {
        guard let cue = activeCue else { return }
        lastError = "Cue flagged for scoped review: \(cue.sayNow.prefix(48))…"
    }

    func saveAnthropicKey() {
        let key = anthropicKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            lastError = "Enter an API key before saving."
            return
        }
        do {
            try keychain.save(key, for: .anthropicAPIKey)
            anthropicKeyInput = ""
            hasAnthropicKey = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteAnthropicKey() {
        do {
            try keychain.delete(.anthropicAPIKey)
            anthropicKeyInput = ""
            hasAnthropicKey = false
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func startCapture() {
        status = .preparing
        lastError = nil
        if source != .microphone { playbackTask = consume(playbackService, from: .system) }
        if source != .system { microphoneTask = consume(transcriptionService, from: .microphone) }
    }

    private func consume(_ service: any Transcribing, from channel: CaptureSource) -> Task<Void, Never> {
        Task {
            do {
                try Task.checkCancellation()
                let updates = try await service.start()
                try Task.checkCancellation()
                for try await update in updates {
                    try Task.checkCancellation()
                    if update.text.isEmpty {
                        if channel == .system {
                            incomingAudio.isAvailable = true
                            incomingAudio.level = update.audioLevel
                        } else {
                            microphone.isAvailable = true
                            microphone.level = update.audioLevel
                        }
                        if status == .preparing { status = .listening }
                    } else {
                        applyTranscript(update, from: channel)
                    }
                }
                throw PlaybackError.unavailable
            } catch {
                guard !Task.isCancelled else { return }
                suspendCapture()
                status = .paused
                lastError = channel.rawValue + " paused the session. " + error.localizedDescription
            }
        }
    }

    private func applyTranscript(_ update: TranscriptionUpdate, from channel: CaptureSource) {
        if let id = partialIDs[channel],
           let index = transcript.firstIndex(where: { $0.id == id }) {
            transcript[index].text = update.text
            transcript[index].isFinal = update.isFinal
        } else {
            let turn = TranscriptTurn(speaker: channel.rawValue, text: update.text, language: Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "Local", isFinal: update.isFinal)
            transcript.append(turn)
            partialIDs[channel] = turn.id
        }

        guard update.isFinal else { return }
        partialIDs[channel] = nil
        if automaticCues && (source != .both || channel == .system) && update.text.contains("?") { requestCue() }
    }

    func requestCue() {
        guard isCapturing, !transcript.isEmpty, !generating else { return }
        let text = String(transcript.suffix(4).map { $0.speaker + ": " + $0.text }.joined(separator: "\n").suffix(3000))
        guard let apiKey = try? keychain.value(for: .anthropicAPIKey), !apiKey.isEmpty else {
            lastError = "Transcript captured. Add an Anthropic API key to generate live cues."
            return
        }
        let provider = ClaudeCueProvider(apiKey: apiKey)
        let context = CueContext(customerName: customerName, scope: selectedScope)
        generating = true
        cueTask = Task {
            defer { if !Task.isCancelled { generating = false } }
            do {
                let cue = try await provider.generateCue(for: text, context: context)
                try Task.checkCancellation()
                enqueue(cue)
            } catch {
                guard !Task.isCancelled else { return }
                lastError = error.localizedDescription
            }
        }
    }

    private var transcriptText: String {
        let heading = "\(customerName)\nExported \(Date().formatted(date: .abbreviated, time: .shortened))\n"
        let body = transcript.map { turn in
            if turn.language == "Imported" { return "\(turn.speaker): \(turn.text)" }
            return "[\(turn.timestamp.formatted(date: .omitted, time: .shortened))] \(turn.speaker): \(turn.text)"
        }.joined(separator: "\n\n")
        return "\(heading)\n\(body)\n"
    }

    private var sanitizedCustomerName: String {
        let value = customerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = value.isEmpty ? "Whisperer" : value
        return base.replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "-", options: .regularExpression)
    }
}
