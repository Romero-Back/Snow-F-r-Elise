/// Keeps the last successful observation separate from stale/error presentation.
struct SelectionRequestState<Value> {
    struct Request: Equatable {
        let key: String
        let generation: UInt64
    }

    private(set) var request: Request?
    private var generation: UInt64 = 0
    private var observation: (key: String, value: Value)?
    private var completed = false
    private var failed = false

    mutating func begin(_ key: String) -> Request {
        generation &+= 1
        let next = Request(key: key, generation: generation)
        if request?.key != key {
            observation = nil
            failed = false
        }
        request = next
        completed = false
        return next
    }

    mutating func complete(_ candidate: Request, value: Value?) -> Bool {
        guard request == candidate, !completed else { return false }
        completed = true
        failed = value == nil
        if let value { observation = (candidate.key, value) }
        return true
    }

    func current(for key: String) -> Value? {
        guard !failed, observation?.key == key else { return nil }
        return observation?.value
    }

    func stale(for key: String) -> Value? {
        guard failed, observation?.key == key else { return nil }
        return observation?.value
    }

    func isPending(for key: String) -> Bool { request?.key == key && !completed }
    func hasError(for key: String) -> Bool { request?.key == key && failed }
}
