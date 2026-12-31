import AppKit
import Combine
import Carbon
import StoreKit

@MainActor
final class HideShortcut {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    static let shared = HideShortcut()
    static let hide = Notification.Name("WhispererHide")

    func register() -> Bool {
        if key != nil { return true }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        if handler == nil {
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                    id.signature == 0x57485350 else { return OSStatus(eventNotHandledErr) }
                Task { @MainActor in NotificationCenter.default.post(name: HideShortcut.hide, object: nil) }
                return noErr
            }, 1, &event, nil, &handler)
            guard result == noErr else { return false }
        }
        return RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(cmdKey | shiftKey | optionKey),
            EventHotKeyID(signature: 0x57485350, id: 1), GetApplicationEventTarget(), 0, &key) == noErr
    }
}

enum MeetingImport {
    struct Line: Decodable {
        struct Speaker: Decodable { let display_name: String? }
        let text: String
        let speaker: Speaker?
    }
    struct Recording: Decodable { let transcript: [Line] }

    static func parse(_ data: Data, extension ext: String) throws -> [TranscriptTurn] {
        guard data.count <= 5_000_000 else { throw CocoaError(.fileReadTooLarge) }
        var rows: [(String, String)] = []
        if ext == "json" {
            let decoder = JSONDecoder()
            let lines: [Line]
            if let recording = try? decoder.decode(Recording.self, from: data) {
                lines = recording.transcript
            } else { lines = try decoder.decode([Line].self, from: data) }
            rows = lines.map { ($0.speaker?.display_name ?? "Imported", $0.text) }
        } else {
            let text = String(data: data, encoding: .utf8) ?? ""
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if ext == "vtt" || ext == "srt" {
                    if line.hasPrefix("WEBVTT") || line.contains("-->") || Int(line) != nil { continue }
                }
                rows.append(("Imported", line))
            }
        }
        let turns = rows.compactMap { speaker, text -> TranscriptTurn? in
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return TranscriptTurn(speaker: speaker, text: text, language: "Imported", isFinal: true)
        }
        guard !turns.isEmpty, turns.count <= 20000 else { throw CocoaError(.fileReadCorruptFile) }
        return turns
    }
}

@MainActor
final class ProAccess: ObservableObject {
    static let productID = "com.sevenbillionanalytics.whisperer.pro.lifetime"
    @Published private(set) var unlocked = false
    @Published private(set) var product: Product?
    @Published var message = ""
    func refresh() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let item) = result, item.productID == Self.productID,
               item.revocationDate == nil { owned = true }
        }
        unlocked = owned
        product = try? await Product.products(for: [Self.productID]).first
    }
    func observe() async {
        for await result in Transaction.updates {
            guard case .verified(let item) = result, item.productID == Self.productID else { continue }
            await refresh()
            await item.finish()
        }
    }
    func purchase() async {
        guard let product else { return }
        do {
            switch try await product.purchase() {
            case .success(.verified(let item)):
                await refresh()
                await item.finish()
            case .pending: message = "Waiting for purchase approval."
            case .userCancelled: break
            default: message = "Purchase could not be verified."
            }
        } catch { message = error.localizedDescription }
    }
    func restore() async {
        do { try await AppStore.sync(); await refresh() }
        catch { message = error.localizedDescription }
    }
}
