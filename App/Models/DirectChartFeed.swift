import Foundation
import Combine

/// Use Apple's replaying Combine publisher for chart event delivery.
/// Identity and ownership remain a thin adapter; no custom callback bus.
final class DirectChartFeed<Snapshot: Equatable> {
    private struct Frame {
        let key: String
        let snapshot: Snapshot
        let tailOnly: Bool
    }
    private let frames = CurrentValueSubject<Frame?, Never>(nil)
    private var owner: UUID?
    private var subscription: AnyCancellable?

    @MainActor
    func publish(key: String, snapshot: Snapshot, tailOnly: Bool = false) {
        let previous = frames.value
        if previous?.key == key && previous?.snapshot == snapshot { return }
        frames.send(Frame(key: key, snapshot: snapshot,
                          tailOnly: tailOnly && previous?.key == key))
    }

    @MainActor
    func attach(key: String, owner: UUID, fallback: Snapshot,
                receiveTail: ((Snapshot) -> Void)? = nil,
                receive: @escaping (Snapshot?, Snapshot) -> Void) {
        subscription?.cancel()
        self.owner = owner
        if frames.value?.key != key {
            frames.send(Frame(key: key, snapshot: fallback, tailOnly: false))
        }
        var previous: Snapshot?
        subscription = frames.compactMap { $0 }.filter { $0.key == key }.sink { frame in
            let prior = previous
            previous = frame.snapshot
            if frame.tailOnly, prior != nil, let receiveTail { receiveTail(frame.snapshot) }
            else { receive(prior, frame.snapshot) }
        }
    }

    @MainActor
    func detach(owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        subscription?.cancel()
        subscription = nil
    }
}
