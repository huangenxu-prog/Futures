import Foundation

@main
struct SSELineBufferSelfTest {
    static func main() {
        struct Tick: Codable, Sendable { let price: Int }
        var frames = SSEFrameDecoder<Tick>()
        var received: [SSEDecodedFrame<Tick>] = []
        try! frames.append(Data("data: {\"pri".utf8), epoch: 1, uptime: 10) { received.append($0) }
        precondition(received.isEmpty)
        try! frames.append(Data("ce\":1}\n\ndata: {\"price\":2}\r\n\n".utf8),
                           epoch: 2, uptime: 20) { received.append($0) }
        precondition(received.map { $0.value.price } == [1, 2])
        precondition(received.map(\.sequence) == [1, 2])
        precondition(received.allSatisfy { $0.epoch == 2 && $0.uptime == 20 })
        print("Decoded SSE frames preserve arrival order and final-chunk timestamps")

        let buffer = SSELineBuffer()
        precondition(buffer.append(Data(": connected\n\nda".utf8)).isEmpty)
        precondition(buffer.append(Data("ta: {\"a\":".utf8)).isEmpty)
        let first = buffer.append(Data("1}\n\n: heartbeat\r\n\r\ndata: {\"a\":2}\r\n\r\n".utf8))
        precondition(first.map { String(decoding: $0, as: UTF8.self) } == ["{\"a\":1}", "{\"a\":2}"])
        let bytes = Array("data: {\"name\":\"棉花\"}\n\n".utf8)
        var delivered: [Data] = []
        for byte in bytes { delivered += buffer.append(Data([byte])) }
        precondition(delivered.count == 1)
        precondition(String(decoding: delivered[0], as: UTF8.self) == "{\"name\":\"棉花\"}")
        precondition(buffer.append(Data("data: one\n".utf8)).isEmpty)
        let multiline = buffer.append(Data("data: two\r\n\r\n".utf8))
        precondition(multiline.map { String(decoding: $0, as: UTF8.self) } == ["one\ntwo"])
        precondition(buffer.append(Data(": heartbeat\n\n".utf8)).isEmpty)
        // Exercise the exact native-byte boundary policy (CR, LF, CRLF,
        // comments, UTF-8 and multiple data lines). No decoded-frame FIFO.
        struct NamedTick: Codable, Sendable { let name: String; let price: Int }
        var native = SSEFrameDecoder<NamedTick>()
        var line = Data()
        var prices: [Int] = []
        let wire = ": connected\r\n\r\ndata: {\"name\":\"棉花\",\r\ndata: \"price\":1}\r\n\r\ndata: {\"name\":\"白糖\",\"price\":2}\n\ndata: {\"name\":\"豆粕\",\"price\":3}\r\r"
        for byte in wire.utf8 {
            line.append(byte)
            guard byte == 10 || byte == 13 else { continue }
            var event: SSEDecodedFrame<NamedTick>?
            try! native.append(line, epoch: 3, uptime: 30) { event = $0 }
            line.removeAll(keepingCapacity: true)
            if let event { prices.append(event.value.price) }
        }
        precondition(prices == [1, 2, 3])
        print("SSE fragmented, multiline and combined transport chunks: OK; native byte boundaries: OK")
    }
}
