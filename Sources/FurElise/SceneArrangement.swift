struct SceneArrangement<Item: Codable>: Codable {
    var active: [Item]
    private(set) var previous: [[Item]] = []

    var canUndo: Bool { !previous.isEmpty }

    mutating func restore(_ items: [Item]) {
        previous.append(active)
        if previous.count > 10 { previous.removeFirst(previous.count - 10) }
        active = items
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let last = previous.popLast() else { return false }
        active = last
        return true
    }
}
