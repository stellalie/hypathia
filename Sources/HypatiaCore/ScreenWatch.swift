import Foundation

/// Decides when the watched window shows something new, from tiny grey copies of it.
/// Camera pictures move all the time, so spots that keep moving are ignored.
public struct ScreenWatch: Sendable {
    public static let width = 64, height = 36
    /// How different a spot must be, from 0 to 255, to count.
    static let step = 24
    private var last: [UInt8] = []
    private var used: [UInt8] = []
    /// For each spot, how often it moved lately: 0 never, 1 always.
    private var motion: [Double] = []

    public init() {}

    /// Give it a new copy every few seconds. True means: new, and no longer changing.
    public mutating func isNew(_ spots: [UInt8]) -> Bool {
        guard spots.count == Self.width * Self.height else { return false }
        defer { last = spots }
        guard !last.isEmpty else {
            motion = Array(repeating: 0, count: spots.count)
            return false
        }
        let moved = zip(spots, last).map { abs(Int($0) - Int($1)) > Self.step }
        for i in motion.indices { motion[i] = motion[i] * 0.7 + (moved[i] ? 0.3 : 0) }
        let calm = motion.indices.filter { motion[$0] < 0.5 }
        guard calm.count > spots.count / 10 else { return false }
        let moving = calm.filter { moved[$0] }.count
        guard Double(moving) < Double(calm.count) * 0.02 else { return false }
        if used.isEmpty { return true }
        let different = calm.filter { abs(Int(spots[$0]) - Int(used[$0])) > Self.step }.count
        return Double(different) > Double(calm.count) * 0.03
    }
    /// Call when the picture that goes with the latest copy is taken for use.
    public mutating func accept() { used = last }
}
