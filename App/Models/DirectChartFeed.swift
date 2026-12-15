import Foundation
import Combine

/// Use Apple's replaying Combine publisher for chart event delivery.
/// Identity and ownership remain a thin adapter; no custom callback bus.
final class DirectChartFeed<Snapshot> {
    private struct Frame {
        let key: String
        let snapshot: Snapshot
        let tailOnly: Bool
        let revision: UUID
    }
    private let frames = CurrentValueSubject<Frame?, Never>(nil)
    private var owner: UUID?
    private var subscription: AnyCancellable?

    @MainActor
    func publish(key: String, snapshot: Snapshot, tailOnly: Bool = false) {
        let previous = frames.value
        let isTail = tailOnly && previous?.key == key
        frames.send(Frame(key: key, snapshot: snapshot, tailOnly: isTail,
                          revision: isTail ? (previous?.revision ?? UUID()) : UUID()))
    }

    // Keep the sole retained snapshot on activity changes; never reuse it
    // under a different symbol, delivery month or timeframe.
    @MainActor
    func prepare(key: String, empty: Snapshot) {
        guard frames.value?.key != key else { return }
        publish(key: key, snapshot: empty)
    }

    // A full SDK resync is compared exactly, once per full frame, not per tick.
    // Unchanged history preserves the existing source revision and indicators.
    @MainActor
    func publishFullIfChanged(key: String, snapshot: Snapshot) where Snapshot: Equatable {
        if let previous = frames.value, previous.key == key, previous.snapshot == snapshot { return }
        publish(key: key, snapshot: snapshot)
    }

    // The existing subject owns the single native transport snapshot.
    // Read it directly instead of retaining copies in the view and host.
    @MainActor
    func current(key: String) -> (snapshot: Snapshot, revision: UUID)? {
        guard let frame = frames.value, frame.key == key else { return nil }
        return (frame.snapshot, frame.revision)
    }

    @MainActor
    func attach(key: String, owner: UUID, fallback: Snapshot,
                receiveTail: ((Snapshot) -> Void)? = nil,
                receive: @escaping (Snapshot) -> Void) {
        subscription?.cancel()
        self.owner = owner
        if frames.value?.key != key {
            frames.send(Frame(key: key, snapshot: fallback, tailOnly: false, revision: UUID()))
        }
        var hasDeliveredBaseline = false
        subscription = frames.compactMap { $0 }.filter { $0.key == key }.sink { frame in
            if frame.tailOnly, hasDeliveredBaseline, let receiveTail {
                receiveTail(frame.snapshot)
            } else {
                hasDeliveredBaseline = true
                receive(frame.snapshot)
            }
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
