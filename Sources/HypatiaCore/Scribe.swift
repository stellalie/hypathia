import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Messages for ElevenLabs' live speech to text.
public enum Scribe {
    public static let sampleRate = 16_000
    /// A quarter of a second of 16-bit mono sound.
    public static let chunkBytes = sampleRate * 2 / 4

    public static func request(key: String) -> URLRequest {
        var c = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        c.queryItems = [
            .init(name: "model_id", value: "scribe_v2_realtime"),
            .init(name: "audio_format", value: "pcm_16000"),
            .init(name: "commit_strategy", value: "vad"),
            .init(name: "vad_silence_threshold_secs", value: "1.0"),
            .init(name: "language_code", value: "en"),
        ]
        var r = URLRequest(url: c.url!)
        r.setValue(key, forHTTPHeaderField: "xi-api-key")
        return r
    }

    public static func chunk(_ pcm: Data, commit: Bool = false) -> String {
        // Base64 has no characters that need escaping in JSON.
        #"{"message_type":"input_audio_chunk","audio_base_64":"\#(pcm.base64EncodedString())","commit":\#(commit),"sample_rate":\#(sampleRate)}"#
    }

    public enum Event: Equatable, Sendable { case started, phrase(String), failed(HelperError), other }

    public static func event(_ message: String) -> Event {
        guard let j = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any],
              let type = j["message_type"] as? String else { return .other }
        switch type {
        case "session_started": return .started
        case "committed_transcript": return .phrase(j["text"] as? String ?? "")
        case "auth_error": return .failed(.init("ElevenLabs refused the key. Check it in Settings.", fatal: true))
        case "quota_exceeded": return .failed(.init("ElevenLabs credit has run out.", fatal: true))
        case "unaccepted_terms": return .failed(.init("Accept the terms on the ElevenLabs website first.", fatal: true))
        case "invalid_request", "input_error", "chunk_size_exceeded":
            return .failed(.init("ElevenLabs could not accept the sound: \((j["error"] as? String ?? type).prefix(160))", fatal: true))
        case "error", "commit_throttled", "rate_limited", "queue_overflow", "resource_exhausted",
             "session_time_limit_exceeded", "insufficient_audio_activity", "transcriber_error":
            return .failed(.init("Speech to text dropped out. Reconnecting."))
        default: return .other
        }
    }
}

/// Cuts a stream of sound into equal pieces.
public struct Chunker: Sendable {
    private var buffer = Data()
    public init() {}
    public mutating func add(_ d: Data) -> [Data] {
        buffer.append(d)
        var out: [Data] = []
        while buffer.count >= Scribe.chunkBytes {
            out.append(Data(buffer.prefix(Scribe.chunkBytes)))
            buffer = Data(buffer.dropFirst(Scribe.chunkBytes))
        }
        return out
    }
    /// What is left at the end, shorter than a full piece.
    public mutating func rest() -> Data { defer { buffer = Data() }; return buffer }
}
