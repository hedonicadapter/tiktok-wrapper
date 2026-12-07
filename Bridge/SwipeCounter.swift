import Foundation

/// Counts videos since the last interrupt by position, like a feed index: `count` is where the
/// current video sits in the run of new videos seen since the last reset. Going back lowers it;
/// going forward over already-counted videos raises it again; only videos never seen before
/// extend the run. Persisted so relaunch doesn't reset progress toward N.
final class SwipeCounter: ObservableObject {
    @Published private(set) var count: Int
    @Published private(set) var total: Int

    private let defaults: UserDefaults
    private var trail: [String]     // ids counted since last reset, in feed order
    private var seen: [String]      // every counted id, ordered for bounded eviction
    private var seenSet: Set<String>
    private let maxSeen = 500

    private enum Key {
        static let count = "tq.swipe.count"
        static let total = "tq.swipe.total"
        static let seen = "tq.swipe.seen"
        static let trail = "tq.swipe.trail"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        count = defaults.integer(forKey: Key.count)
        total = defaults.integer(forKey: Key.total)
        seen = defaults.stringArray(forKey: Key.seen) ?? []
        seenSet = Set(seen)
        trail = defaults.stringArray(forKey: Key.trail) ?? []
        // Older builds stored only the count: keep it, with placeholders for the positions.
        if trail.count < count { trail = (0..<count).map { "pre:\($0)" } }
    }

    /// The video on screen changed. Returns true if it was new (extended the run).
    @discardableResult
    func visit(_ id: String) -> Bool {
        if let i = trail.firstIndex(of: id) {
            count = i + 1
            persist()
            return false
        }
        // Seen before the last reset (scrolled back past the run, or a repeat): position unknown.
        guard !seenSet.contains(id) else { return false }
        seenSet.insert(id)
        seen.append(id)
        if seen.count > maxSeen {
            let evicted = seen.removeFirst()
            seenSet.remove(evicted)
        }
        // New video right after the current one; anything after it in the run no longer applies.
        trail = Array(trail.prefix(count)) + [id]
        count = trail.count
        total += 1
        persist()
        return true
    }

    func shouldFire(interval: Int) -> Bool {
        interval > 0 && count >= interval
    }

    func reset() {
        count = 0
        trail = []
        persist()
    }

    private func persist() {
        defaults.set(count, forKey: Key.count)
        defaults.set(total, forKey: Key.total)
        defaults.set(seen, forKey: Key.seen)
        defaults.set(trail, forKey: Key.trail)
    }
}
