import Foundation

/// Lossless JSON boundary for PineTS drawing output, independent of either native renderer.
/// Preserve options and object payloads even when an adapter has not implemented their style.
enum PinePlotValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String)
    case array([PinePlotValue]), object([String:PinePlotValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self), v.isFinite { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([PinePlotValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String:PinePlotValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    var text: String? { if case .string(let v) = self { return v }; return nil }
    var number: Double? { if case .number(let v) = self { return v }; return nil }
    var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    var fields: [String:PinePlotValue]? { if case .object(let v) = self { return v }; return nil }
    var items: [PinePlotValue]? { if case .array(let v) = self { return v }; return nil }
    subscript(_ key:String) -> PinePlotValue? { fields?[key] }
}

struct PinePlotFrame: Decodable, Equatable, Sendable {
    struct Entry: Decodable, Equatable, Sendable {
        let id: String
        let payload: PinePlotValue
        var title: String { payload["title"]?.text ?? id }
        var options: [String:PinePlotValue] { payload["options"]?.fields ?? [:] }
        var style: String { options["style"]?.text ?? "style_line" }
        var isObjectCollection: Bool { id.hasPrefix("__") && id.hasSuffix("__") }
        var points: [Point] { (payload["data"]?.items ?? []).compactMap(Point.init) }
        var fillTargets: [String] {
            ["plot1","plot2"].compactMap { payload[$0]?.text ?? options[$0]?.text }
        }
    }
    struct Point: Equatable, Sendable {
        let timestampMS: Int64
        let value: PinePlotValue
        let options: [String:PinePlotValue]
        init?(_ raw:PinePlotValue) {
            guard let time = raw["time"]?.number, let ms = Int64(exactly:time) else { return nil }
            timestampMS=ms
            value=raw["value"] ?? .null
            options=raw["options"]?.fields ?? [:]
        }
        var color: String? { options["color"]?.text }
        var text: String? { options["text"]?.text }
        var glyph: String? { options["char"]?.text }
        var location: String? { options["location"]?.text }
        var offset: Double { options["offset"]?.number ?? 0 }
        var isSignal: Bool {
            if let b=value.bool { return b }
            if let n=value.number { return n != 0 }
            return false
        }
    }
    struct Metadata: Decodable, Equatable, Sendable {
        struct Input: Decodable, Equatable, Identifiable, Sendable {
            let id, name, type: String
            let defval: PinePlotValue?
            let options: [PinePlotValue]?
        }
        let title: String
        let overlay: Bool
        let inputs: [Input]
    }
    var metadata: Metadata? = nil
    let entries: [Entry]
    func entry(_ title:String) -> Entry? { entries.first { !$0.isObjectCollection && $0.title == title } }
}
