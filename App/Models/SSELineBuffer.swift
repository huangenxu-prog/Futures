import Foundation

/// Adapter around LaunchDarkly swift-eventsource 3.4.0's unmodified
/// UTF8LineParser and EventParser. Network ownership stays with URLSession
/// so redirects carrying the private gateway key remain forbidden.
private final class SSEPayloadHandler: EventHandler {
    var messages: [Data] = []
    func onOpened() {}
    func onClosed() {}
    func onComment(comment: String) {}
    func onError(error: Error) {}
    func onMessage(eventType: String, messageEvent: MessageEvent) {
        guard !messageEvent.data.isEmpty else { return }
        messages.append(Data(messageEvent.data.utf8))
    }
}

/// One parser per native stream reader. Dispatch only complete SSE events.
final class SSELineBuffer {
    private let handler = SSEPayloadHandler()
    private let lines = UTF8LineParser()
    private lazy var parser = EventParser(handler: handler, initialEventId: "", initialRetry: 1)

    func append(_ chunk: Data) -> [Data] {
        for line in lines.append(chunk) { parser.parse(line: line) }
        let result = handler.messages
        handler.messages.removeAll(keepingCapacity: true)
        return result
    }
}

struct SSEDecodedFrame<Value: Sendable>: Sendable {
    let value: Value
    let sequence: Int
    let epoch: Double
    let uptime: Double
    let decodedUptime: Double
    let jsonDecodeSeconds: Double?
}

/// Delivers a complete JSON frame with its final input's observation time.
/// Called by a single stream reader, with no independent frame queue.
struct SSEFrameDecoder<Value: Decodable & Sendable> {
    private let lines = SSELineBuffer()
    private let decoder = JSONDecoder()
    private var sequence = 0

    mutating func append(_ chunk: Data, epoch: Double, uptime: Double,
                         measureJSON: Bool = false,
                         onFrame: (SSEDecodedFrame<Value>) -> Void) throws {
        for payload in lines.append(chunk) {
            let jsonStarted = measureJSON ? ProcessInfo.processInfo.systemUptime : nil
            let value = try decoder.decode(Value.self, from: payload)
            let decodedAt = ProcessInfo.processInfo.systemUptime
            sequence += 1
            onFrame(SSEDecodedFrame(value: value, sequence: sequence, epoch: epoch,
                                    uptime: uptime, decodedUptime: decodedAt,
                                    jsonDecodeSeconds: jsonStarted.map { decodedAt - $0 }))
        }
    }
}
