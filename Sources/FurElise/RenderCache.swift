/// Main-thread-only estimated pixel budget; live sprites retain their own textures.
final class RenderCache<Key: Hashable, Value> {
    private let budget: Int
    private let maxEntries: Int
    private var entries: [Key: (value: Value, cost: Int, touch: UInt64)] = [:]
    private var clock: UInt64 = 0
    private var used = 0

    init(budget: Int, maxEntries: Int) { self.budget = budget; self.maxEntries = maxEntries }

    subscript(key: Key) -> Value? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.touch = clock
        entries[key] = entry
        return entry.value
    }

    func put(_ value: Value, for key: Key, cost: Int) {
        remove(key)
        guard cost <= budget else { return }
        while used > budget - cost || entries.count >= maxEntries {
            guard let leastUsed = entries.min(by: { $0.value.touch < $1.value.touch })?.key else { break }
            remove(leastUsed)
        }
        clock &+= 1
        entries[key] = (value, cost, clock)
        used += cost
    }

    private func remove(_ key: Key) {
        if let entry = entries.removeValue(forKey: key) { used -= entry.cost }
    }
}
