import Foundation

/// Collects finished phrases and decides when there is enough new talk to update the window.
/// Kept in memory only.
public struct Transcript: Sendable {
    public static let minWords = 40
    public static let minGap: TimeInterval = 30
    /// After this long, even a short remark gets an update.
    public static let maxWait: TimeInterval = 60

    /// Text already shown to Claude, in the pieces it was sent. Never edited, so prompt caching works.
    public private(set) var sent: [String] = []
    private var waiting: [(who: String, text: String)] = []
    private var firstWaiting: Date?
    private var lastUpdate: Date?

    public init() {}

    public mutating func add(_ text: String, who: String, at now: Date) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if waiting.last?.who == who { waiting[waiting.count - 1].text += " " + t } else { waiting.append((who, t)) }
        if firstWaiting == nil { firstWaiting = now }
    }

    public var pending: String { waiting.map { "\($0.who): \($0.text)" }.joined(separator: "\n") }

    /// `newPicture`: the watched window shows something new, which is worth an update even if nobody spoke.
    public func isDue(at now: Date, newPicture: Bool = false) -> Bool {
        if let last = lastUpdate, now.timeIntervalSince(last) < Self.minGap { return false }
        if newPicture { return true }
        guard let first = firstWaiting else { return false }
        let words = waiting.reduce(0) { $0 + $1.text.split(separator: " ").count }
        return words >= Self.minWords || now.timeIntervalSince(first) >= Self.maxWait
    }

    /// Takes the waiting text for one update. Call `restore` if that update fails.
    public mutating func take(at now: Date) -> String {
        let t = pending
        waiting = []; firstWaiting = nil; lastUpdate = now
        return t
    }
    public mutating func commit(_ part: String) { if !part.isEmpty { sent.append(part) } }
    public mutating func restore(_ part: String, at now: Date) {
        guard !part.isEmpty else { return }
        let old = part.split(separator: "\n").map { line -> (who: String, text: String) in
            let bits = line.split(separator: ":", maxSplits: 1).map(String.init)
            return bits.count == 2 ? (bits[0], bits[1].trimmingCharacters(in: .whitespaces)) : ("Call", String(line))
        }
        waiting = old + waiting
        firstWaiting = firstWaiting ?? now
    }
}
