import AVFoundation
import CoreGraphics
import Foundation
import HypathiaCore

@MainActor
final class MeetingSession {
    enum Phase: String, Encodable { case idle, starting, listening, stopping }
    struct View: Encodable {
        var phase = Phase.idle
        var message = ""
        var needsPermission = false
        var hasClaudeKey = false
        var hasElevenKey = false
        var useBedrock = false
        var region = "ap-southeast-2"
        var notes = ""
        var noteList: [String] = []
        var thinking = false
        var heardWords = 0
        var screen: Screen?
        var reply = ""
        var windows: [WindowCapture.Choice] = []
        /// The window being watched, 0 for none.
        var watching: UInt32 = 0
    }
    /// Stops by itself after this long with nobody talking, so a forgotten window doesn't keep listening.
    private static let quietLimit: TimeInterval = 600
    private static let lookEvery: Duration = .seconds(4)

    private(set) var view = View() { didSet { onChange?() } }
    var onChange: (() -> Void)?
    var notes: String {
        get { view.notes }
        set {
            UserDefaults.standard.set(newValue, forKey: "notes")
            view.notes = newValue
            view.noteList = Notes.list(newValue)
        }
    }

    private var transcript = Transcript()
    private var capture: SoundCapture?
    private var feeds: [Task<Void, Never>] = []
    private var looker: Task<Void, Never>?
    private var watch = ScreenWatch()
    /// The last picture used or waiting, kept in memory only.
    private var picture: Data?
    private var pictureIsNew = false
    private var ticker: Task<Void, Never>?
    private var helpTask: Task<Void, Never>?
    private var lastHeard = Date()
    /// Goes up on every start, so late answers from an earlier meeting are dropped.
    private var run = 0
    private let http = URLSession(configuration: .ephemeral)

    init() {
        let saved = UserDefaults.standard.string(forKey: "notes") ?? ""
        view.notes = saved
        view.noteList = Notes.list(saved)
        view.useBedrock = UserDefaults.standard.bool(forKey: "useBedrock")
        view.region = UserDefaults.standard.string(forKey: "region") ?? view.region
        view.hasClaudeKey = route != nil
        view.hasElevenKey = Keychain.read("elevenlabs") != nil
    }

    private var route: ClaudeRoute? {
        view.useBedrock ? Keychain.read("bedrock").map { .bedrock(key: $0, region: view.region) }
            : Keychain.read("claude").map { .anthropic(key: $0) }
    }

    func setRoute(bedrock: Bool, region: String) {
        guard view.phase == .idle, ClaudeRoute.regions[region] != nil else { return }
        UserDefaults.standard.set(bedrock, forKey: "useBedrock")
        UserDefaults.standard.set(region, forKey: "region")
        view.useBedrock = bedrock
        view.region = region
        view.hasClaudeKey = route != nil
    }

    /// `claude` is the key for the route picked in Settings.
    func saveKeys(claude: String, eleven: String) {
        for (name, value) in [(view.useBedrock ? "bedrock" : "claude", claude), ("elevenlabs", eleven)] {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty, !Keychain.save(v, name: name) { view.message = "Your Mac's Keychain did not save the key."; return }
        }
        view.hasClaudeKey = route != nil
        view.hasElevenKey = Keychain.read("elevenlabs") != nil
        view.message = "Keys saved in your Mac's Keychain."
    }

    func listWindows() {
        Task { view.windows = await WindowCapture.choices() }
    }

    /// Looks at the picked window every few seconds and keeps a picture only when it shows something new.
    private func look(at id: UInt32, run my: Int) async {
        var misses = 0
        while !Task.isCancelled, my == run {
            if let shot = await WindowCapture.shot(of: id) {
                guard my == run, !Task.isCancelled else { return }
                misses = 0
                if watch.isNew(shot.spots) { watch.accept(); picture = shot.jpeg; pictureIsNew = true }
            } else {
                misses += 1
                if misses == 5, my == run, !Task.isCancelled {
                    view.watching = 0
                    view.message = "The window you picked is gone. Still listening."
                    return
                }
            }
            try? await Task.sleep(for: Self.lookEvery)
        }
    }

    func start(mic: Bool, window: UInt32) {
        guard view.phase == .idle else { return }
        guard let eleven = Keychain.read("elevenlabs"), route != nil else {
            view.message = "Add both keys in Settings first."
            return
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            view.needsPermission = true
            view.message = "Your Mac must allow this first. Turn on Hypathia in the list, then quit and reopen it."
            return
        }
        run += 1
        let my = run
        transcript = Transcript()
        watch = ScreenWatch(); picture = nil; pictureIsNew = false; view.watching = 0
        view.screen = nil; view.heardWords = 0; view.reply = ""; view.message = ""; view.needsPermission = false
        view.phase = .starting
        Task {
            if mic, await !AVCaptureDevice.requestAccess(for: .audio) {
                view.phase = .idle
                view.message = "The microphone is not allowed. Untick \"Hear me too\", or allow it in System Settings."
                return
            }
            let (callSound, callIn) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(400))
            let (micSound, micIn) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(400))
            let c = SoundCapture(call: callIn, mic: mic ? micIn : nil) { [weak self] text in
                Task { @MainActor in self?.stop(because: "Your Mac stopped the sound: \(text)") }
            }
            do { try await c.start() } catch {
                c.finish()
                view.phase = .idle
                view.message = "Could not hear the call: \(error.localizedDescription)"
                return
            }
            guard my == run, view.phase == .starting else { await c.stop(); return }
            capture = c
            lastHeard = Date()
            view.phase = .listening
            feeds = [feed(callSound, who: "Call", key: eleven, run: my)]
            if mic { feeds.append(feed(micSound, who: "Me", key: eleven, run: my)) }
            if window != 0 {
                view.watching = window
                looker = Task { [weak self] in await self?.look(at: window, run: my) }
            }
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    self?.tick()
                }
            }
        }
    }

    private func feed(_ sound: AsyncStream<Data>, who: String, key: String, run my: Int) -> Task<Void, Never> {
        let f = ScribeFeed(Scribe.request(key: key)) { [weak self] event in
            await self?.heard(event, who: who, run: my)
        }
        return Task { await f.run(sound) }
    }

    private func heard(_ event: ScribeFeed.Event, who: String, run my: Int) {
        guard my == run else { return }
        switch event {
        case .phrase(let text):
            lastHeard = Date()
            transcript.add(text, who: who, at: lastHeard)
            view.heardWords += text.split(separator: " ").count
        case .status(let text): view.message = text
        case .fatal(let text): stop(because: text)
        }
    }

    private func tick() {
        guard view.phase == .listening else { return }
        if Date().timeIntervalSince(lastHeard) > Self.quietLimit { return stop(because: "Stopped: nobody spoke for 10 minutes.") }
        if transcript.isDue(at: Date(), newPicture: pictureIsNew) { Task { await update() } }
    }

    private func update() async {
        guard !view.thinking, pictureIsNew || !transcript.pending.isEmpty, let route else { return }
        let my = run, noteCount = view.noteList.count
        let part = transcript.take(at: Date())
        let shown = pictureIsNew ? picture : nil
        pictureIsNew = false
        view.thinking = true
        defer { view.thinking = false }
        do {
            let req = try ClaudeAPI.updateRequest(route: route, notes: view.notes, sent: transcript.sent, new: part, screen: view.screen, picture: shown)
            let (data, res) = try await http.data(for: req)
            guard my == run else { return }
            view.screen = try ClaudeAPI.screen(status: (res as? HTTPURLResponse)?.statusCode ?? 0, data: data, noteCount: noteCount)
            transcript.commit(part)
            if view.phase == .listening { view.message = "" }
        } catch {
            guard my == run else { return }
            transcript.restore(part, at: Date())
            if shown != nil { pictureIsNew = true }
            let e = error as? HelperError ?? HelperError("No connection to Claude. Trying again soon.")
            if e.fatal { stop(because: e.message) } else { view.message = e.message }
        }
    }

    func stop(because reason: String) {
        guard view.phase == .listening || view.phase == .starting else { return }
        let wasListening = view.phase == .listening
        view.phase = .stopping
        view.message = reason
        ticker?.cancel(); ticker = nil
        looker?.cancel(); looker = nil
        Task {
            await capture?.stop()
            capture = nil
            for f in feeds { await f.value }
            feeds = []
            while view.thinking { try? await Task.sleep(for: .milliseconds(200)) }
            // Catch the last words, unless something already went wrong.
            if wasListening, reason.isEmpty { await update() }
            view.phase = .idle
            view.watching = 0
        }
    }

    func help(_ kind: ClaudeAPI.Help, rough: String) {
        guard let route else { return }
        guard picture != nil || !(transcript.sent.isEmpty && transcript.pending.isEmpty) else { view.reply = "Nothing heard yet."; return }
        helpTask?.cancel()
        view.reply = "Thinking..."
        let sent = transcript.sent, new = transcript.pending, notes = view.notes, shown = picture
        helpTask = Task {
            do {
                let req = try ClaudeAPI.helpRequest(route: route, notes: notes, sent: sent, new: new, rough: rough, kind: kind, picture: shown)
                let (data, res) = try await http.data(for: req)
                let text = try ClaudeAPI.text(status: (res as? HTTPURLResponse)?.statusCode ?? 0, data: data)
                if !Task.isCancelled { view.reply = text }
            } catch {
                if !Task.isCancelled { view.reply = (error as? HelperError)?.message ?? "No connection to Claude. Try again." }
            }
        }
    }
}
