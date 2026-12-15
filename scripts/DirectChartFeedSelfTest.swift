import Foundation

@main
struct DirectChartFeedSelfTest {
    @MainActor static func main() {
        let feed = DirectChartFeed<[Int]>()
        let a = UUID(), b = UUID()
        var deliveries: [[Int]] = []
        feed.publish(key: "CF/300", snapshot: [1, 2])
        feed.attach(key: "CF/300", owner: a, fallback: []) { incoming in deliveries.append(incoming) }
        precondition(deliveries == [[1, 2]])
        let firstRevision = feed.current(key: "CF/300")!.revision
        precondition(feed.current(key: "CF/300")?.snapshot == [1, 2])
        precondition(feed.current(key: "CF/900") == nil)
        feed.publish(key: "CF/300", snapshot: [1, 3])
        precondition(deliveries == [[1, 2], [1, 3]])
        precondition(feed.current(key: "CF/300")!.revision != firstRevision)
        feed.publish(key: "CF/300", snapshot: [1, 3])
        precondition(deliveries.count == 3)
        feed.publish(key: "CF/900", snapshot: [4, 5])
        precondition(deliveries.count == 3)
        feed.attach(key: "CF/900", owner: b, fallback: []) { incoming in deliveries.append(incoming) }
        feed.detach(owner: a)
        feed.publish(key: "CF/900", snapshot: [4, 6])
        precondition(deliveries == [[1, 2], [1, 3], [1, 3], [4, 5], [4, 6]])
        feed.detach(owner: b)
        feed.publish(key: "CF/900", snapshot: [4, 7])
        precondition(deliveries.count == 5)
        let c = UUID()
        var tails: [[Int]] = []
        var full: [[Int]] = []
        feed.attach(key: "CF/900", owner: c, fallback: [], receiveTail: { incoming in
            precondition(feed.current(key: "CF/900")?.snapshot == incoming)
            tails.append(incoming)
        }) { incoming in
            precondition(feed.current(key: "CF/900")?.snapshot == incoming)
            full.append(incoming)
        }
        let base = feed.current(key: "CF/900")!.revision
        feed.publish(key: "CF/900", snapshot: [4, 8], tailOnly: true)
        feed.publish(key: "CF/900", snapshot: [4, 8], tailOnly: true)
        precondition(feed.current(key: "CF/900")!.revision == base)
        feed.publish(key: "CF/900", snapshot: [5, 8, 9])
        precondition(feed.current(key: "CF/900")!.revision != base)
        precondition(tails == [[4, 8], [4, 8]])
        precondition(full == [[4, 7], [5, 8, 9]])
        feed.detach(owner: c)
        feed.publish(key: "CF/900", snapshot: [5, 8, 10], tailOnly: true)
        feed.attach(key: "CF/900", owner: UUID(), fallback: [], receiveTail: { tails.append($0) }) { incoming in full.append(incoming) }
        precondition(full.last == [5, 8, 10] && tails.count == 2)
        // Retained pages reuse their exact transport frame and revision.
        let retained = DirectChartFeed<[Int]>()
        let key = "SHFE.cu2701/2701/15"
        retained.prepare(key: key, empty: [])
        precondition(retained.current(key: key)?.snapshot == [])
        retained.publishFullIfChanged(key: key, snapshot: [100, 101, 102])
        let revision = retained.current(key: key)!.revision
        var resumed: [[Int]] = []
        let owner = UUID()
        retained.attach(key: key, owner: owner, fallback: []) { resumed.append($0) }
        retained.detach(owner: owner)
        retained.prepare(key: key, empty: [])
        precondition(retained.current(key: key)?.snapshot == [100, 101, 102])
        precondition(retained.current(key: key)?.revision == revision)
        retained.attach(key: key, owner: owner, fallback: []) { resumed.append($0) }
        retained.publishFullIfChanged(key: key, snapshot: [100, 101, 102])
        precondition(resumed == [[100, 101, 102], [100, 101, 102]])
        precondition(retained.current(key: key)?.revision == revision)
        // Same-tail correction, missed bars during disconnect, then live tail.
        retained.publishFullIfChanged(key: key, snapshot: [101, 103, 104])
        let syncedRevision = retained.current(key: key)!.revision
        precondition(syncedRevision != revision)
        retained.publish(key: key, snapshot: [103, 104, 105], tailOnly: true)
        precondition(retained.current(key: key)?.revision == syncedRevision)
        precondition(retained.current(key: key)?.snapshot == [103, 104, 105])
        // Delivery or period changes cannot show a retained mismatched frame.
        retained.prepare(key: "SHFE.cu2701/2701/5", empty: [])
        precondition(retained.current(key: key) == nil)
        precondition(retained.current(key: "SHFE.cu2701/2701/5")?.snapshot == [])
        retained.prepare(key: "SHFE.cu2702/2702/5", empty: [])
        precondition(retained.current(key: "SHFE.cu2701/2701/5") == nil)
        precondition(retained.current(key: "SHFE.cu2702/2702/5")?.snapshot == [])
        print("Direct chart delivery, replay, ordered events, explicit tail path and lifecycle: OK")
    }
}
