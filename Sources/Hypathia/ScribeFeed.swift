import Foundation
import HypathiaCore

/// Sends one stream of sound to ElevenLabs and hands back finished phrases. Reconnects by itself.
actor ScribeFeed {
    enum Event: Sendable { case phrase(String), status(String), fatal(String) }

    private let request: URLRequest
    private let tell: @Sendable (Event) async -> Void
    private var socket: URLSessionWebSocketTask?
    private var started = false
    private var dead = false
    private var failures = 0
    private var retryAt = Date.distantPast
    private var chunker = Chunker()
    private var backlog: [Data] = []
    private let http = URLSession(configuration: .ephemeral)

    init(_ request: URLRequest, tell: @escaping @Sendable (Event) async -> Void) { self.request = request; self.tell = tell }

    func run(_ sound: AsyncStream<Data>) async {
        for await pcm in sound {
            if dead { continue }
            backlog += chunker.add(pcm)
            // While reconnecting, keep the newest 10 seconds.
            if backlog.count > 40 { backlog.removeFirst(backlog.count - 40) }
            await flush()
        }
        if started, !dead, let s = socket {
            await flush()
            // Pad with silence to a full piece, then ask for the last words.
            var last = chunker.rest()
            last.append(Data(count: Scribe.chunkBytes - last.count))
            try? await s.send(.string(Scribe.chunk(last, commit: true)))
            try? await Task.sleep(for: .milliseconds(1500))
        }
        dead = true
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        http.invalidateAndCancel()
    }

    private func flush() async {
        if socket == nil {
            guard Date() >= retryAt else { return }
            let s = http.webSocketTask(with: request)
            socket = s
            s.resume()
            Task { await self.listen(s) }
        }
        guard started, let s = socket else { return }
        while started, socket === s, !backlog.isEmpty {
            let next = backlog.removeFirst()
            do { try await s.send(.string(Scribe.chunk(next))) } catch { await dropped(s, nil); return }
        }
    }

    private func listen(_ s: URLSessionWebSocketTask) async {
        while true {
            do {
                let m = try await s.receive()
                guard case .string(let text) = m else { continue }
                switch Scribe.event(text) {
                case .started:
                    started = true
                    if failures > 0 { await tell(.status("")) }
                case .phrase(let p):
                    failures = 0
                    await tell(.phrase(p))
                case .failed(let e):
                    if e.fatal { await die(e.message) } else { await dropped(s, e.message) }
                    return
                case .other: break
                }
            } catch {
                let code = (s.response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 401 || code == 403 { await die("ElevenLabs refused the key. Check it in Settings.") } else { await dropped(s, nil) }
                return
            }
        }
    }

    private func dropped(_ s: URLSessionWebSocketTask, _ message: String?) async {
        guard socket === s, !dead else { return }
        s.cancel(with: .goingAway, reason: nil)
        socket = nil; started = false
        failures += 1
        retryAt = Date().addingTimeInterval(min(30, pow(2, Double(failures - 1))))
        // One drop after a silence is normal, so stay quiet about it.
        if failures > 1 { await tell(.status(message ?? "Speech to text dropped out. Reconnecting.")) }
    }

    private func die(_ message: String) async {
        guard !dead else { return }
        dead = true
        await tell(.fatal(message))
    }
}
