import Synchronization

/// A cancel flag that is raised from any thread while a recognizer works on its own.
final class AbortFlag: Sendable {
    private let value = Atomic<Bool>(false)
    var isRaised: Bool { value.load(ordering: .relaxed) }
    func raise() { value.store(true, ordering: .relaxed) }
    func lower() { value.store(false, ordering: .relaxed) }
}
