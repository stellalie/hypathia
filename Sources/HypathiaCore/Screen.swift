import Foundation

/// What the window shows. Claude returns a new one each time.
public struct Screen: Codable, Equatable, Sendable {
    public struct Node: Codable, Equatable, Sendable {
        public var id, label, status, note: String
    }
    public struct Edge: Codable, Equatable, Sendable {
        public var from, to: String
    }
    public struct Question: Codable, Equatable, Sendable {
        public var q, why: String
        /// 1-based number of the note it comes from, 0 if none.
        public var note: Int
    }
    public var now: String
    public var decided, me: [String]
    public var nodes: [Node]
    public var edges: [Edge]
    public var questions: [Question]

    /// Drops anything the window can't draw: repeated boxes, arrows to nowhere, extra questions.
    public func cleaned(noteCount: Int) -> Screen {
        var out = self
        var seen = Set<String>()
        out.nodes = Array(nodes.filter { !$0.id.isEmpty && !$0.label.isEmpty && seen.insert($0.id).inserted }.prefix(9))
        let ids = Set(out.nodes.map(\.id))
        out.edges = edges.filter { ids.contains($0.from) && ids.contains($0.to) && $0.from != $0.to }
        out.decided = Array(decided.filter { !$0.isEmpty }.prefix(5))
        out.me = Array(me.filter { !$0.isEmpty }.prefix(5))
        out.questions = questions.filter { !$0.q.isEmpty }.prefix(3).map {
            var q = $0
            if !(1...max(noteCount, 1)).contains(q.note) || noteCount == 0 { q.note = 0 }
            return q
        }
        return out
    }
}

public enum Notes {
    public static func list(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    static func numbered(_ text: String) -> String {
        let l = list(text)
        return l.isEmpty ? "(no notes)" : l.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }
}
