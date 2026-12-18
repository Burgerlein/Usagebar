import Foundation

/// Chart series highlighted via the legend pills. None highlighted: every series is shown normally;
/// otherwise the highlighted ones stand out and all others are dimmed.
public struct HighlightState<Key: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var keys: Set<Key> = []

    public init(_ keys: Set<Key> = []) { self.keys = keys }

    /// Adds the series, or removes it when it is already highlighted.
    public mutating func toggle(_ key: Key) {
        if keys.remove(key) == nil { keys.insert(key) }
    }

    public func isHighlighted(_ key: Key) -> Bool { keys.contains(key) }

    /// Another series is highlighted and this one is not.
    public func isDimmed(_ key: Key) -> Bool { !keys.isEmpty && !keys.contains(key) }
}
