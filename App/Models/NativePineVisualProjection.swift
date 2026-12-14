import Foundation

/// Visual-only projection of an already-computed Pine frame onto candle indices.
/// Retains the upstream payload; never infers a trend from price or recomputes signals.
struct NativePineVisualProjection: Encodable, Sendable {
    struct Point: Encodable, Equatable, Sendable {
        let index: Int
        let value: Double
        let color: String?
    }
    struct Segment: Encodable, Equatable, Sendable {
        let first: Point
        let last: Point
    }
    struct GradientSample: Encodable, Equatable, Sendable {
        let index: Int
        let top: Double
        let bottom: Double
        let topColor: String
        let bottomColor: String
    }
    struct GradientStrip: Encodable, Equatable, Sendable {
        let first: GradientSample
        let last: GradientSample
    }
    struct Series: Encodable, Sendable {
        let id: String
        let title: String
        let segments: [Segment]
        let width: Double
        let dash: [Double]
        let stepped: Bool
    }
    struct GradientSeries: Encodable, Sendable {
        let id: String
        let title: String
        let strips: [GradientStrip]
    }
    struct AbsoluteMarker: Encodable, Equatable, Sendable {
        let id: String
        let index: Int
        let value: Double
        let shape: String?
        let color: String?
    }

    struct PaintedCandle: Encodable, Equatable, Sendable {
        let index: Int
        let open, high, low, close: Double
        let bodyColor, wickColor, borderColor: String?
    }
    struct Label: Encodable, Equatable, Sendable {
        let index: Int
        let value: Double
        let text: String
        let style: String
        let color: String?
        let textColor: String?
        let size: String?
    }
    struct Histogram: Encodable, Sendable {
        let title: String
        let points: [Point]
        let baseline: Double
        let width: Double
    }

    struct PositionedGlyph: Encodable, Sendable {
        let index: Int
        let text: String
        let color: String?
        let location: String
    }
    struct Level: Encodable, Sendable {
        let value: Double
        let color: String?
    }
    let tables: [PinePlotValue]
    let glyphs: [PositionedGlyph]
    let levels: [Level]
    let circles: [Histogram]
    let paintedCandles: [PaintedCandle]
    let labels: [Label]
    let histograms: [Histogram]
    let frame: PinePlotFrame
    let lines: [Series]
    let gradients: [GradientSeries]
    let markers: [AbsoluteMarker]
    /// Diagnostics only. Unmapped visible data must be handled before app activation.
    let unsupported: [String]
    let unmatchedTimestamps: [Int64]

    private enum CodingKeys: String, CodingKey {
        case tables, glyphs, levels, circles, paintedCandles, labels, histograms, lines, gradients, markers, unsupported, unmatchedTimestamps
    }

    init(frame: PinePlotFrame, timestampsMS: [Int64], candleValues: [[Double]] = []) {
        self.frame = frame
        let indices = Dictionary(timestampsMS.enumerated().map { ($0.element, $0.offset) },
                                 uniquingKeysWith: { first, _ in first })
        var lines: [Series] = []
        var gradients: [GradientSeries] = []
        var markers: [AbsoluteMarker] = []
        var paintedCandles: [PaintedCandle] = []
        var labels: [Label] = []
        var histograms: [Histogram] = []
        var tables: [PinePlotValue] = []
        var glyphs: [PositionedGlyph] = []
        var levels: [Level] = []
        var circles: [Histogram] = []
        var unsupported = Set<String>()
        var unmatched = Set<Int64>()
        if indices.count != timestampsMS.count { unsupported.insert("duplicate candle times") }

        func index(_ point: PinePlotFrame.Point) -> Int? {
            guard let value = indices[point.timestampMS] else {
                unmatched.insert(point.timestampMS)
                return nil
            }
            return value
        }
        let fillTargetIDs = Set(frame.entries.flatMap(\.fillTargets))
        var fillTargets: [String: [Int64: Double]] = [:]
        for entry in frame.entries where fillTargetIDs.contains(entry.id) {
            fillTargets[entry.id] = Dictionary(entry.points.compactMap { point in
                point.value.number.map { (point.timestampMS, $0) }
            }, uniquingKeysWith: { _, latest in latest })
        }

        for entry in frame.entries {
            let points = entry.points
            if entry.isObjectCollection {
                // PineTS stores the current live objects on the last container
                // sample. Do not replay deleted historical label snapshots.
                let objects = points.last?.value.items ?? []
                if entry.id == "__labels__" {
                    for object in objects where object["_deleted"]?.bool != true {
                        let xloc = object["xloc"]?.text?.lowercased() ?? "bar_index"
                        let yloc = object["yloc"]?.text?.lowercased() ?? "price"
                        guard yloc == "price" || yloc == "pr",
                              let x = object["x"]?.number, let y = object["y"]?.number,
                              let raw = Int64(exactly: x) else {
                            unsupported.insert("label coordinates"); continue
                        }
                        let resolved: Int?
                        if xloc == "bt" || xloc.contains("time") {
                            resolved = indices[raw]
                        } else if xloc == "bi" || xloc.contains("index") {
                            resolved = Int(exactly: raw).flatMap { timestampsMS.indices.contains($0) ? $0 : nil }
                        } else { resolved = nil }
                        guard let i = resolved else {
                            unsupported.insert("label outside current candle indices"); continue
                        }
                        let style = (object["style"]?.text ?? "").replacingOccurrences(of: "style_", with: "")
                        guard style == "label_up" || style == "label_down" else {
                            unsupported.insert("label style: " + style); continue
                        }
                        labels.append(Label(index: i, value: y,
                            text: object["text"]?.text ?? "", style: style,
                            color: object["color"]?.text, textColor: object["textcolor"]?.text,
                            size: object["size"]?.text))
                    }
                } else if entry.id == "__tables__" {
                    tables += objects.filter { $0["_deleted"]?.bool != true && !($0["cells"]?.items ?? []).isEmpty }
                } else if !objects.isEmpty { unsupported.insert(entry.id) }
                continue
            }
            if let display = entry.options["display"]?.text,
               display != "all", !display.contains("pane") { continue }
            if points.contains(where: { ($0.options["offset"]?.number ?? entry.options["offset"]?.number ?? 0) != 0 }) {
                unsupported.insert("offset: " + entry.title)
                continue
            }
            switch entry.style {
            case "style_line", "style_linebr", "style_stepline", "style_steplinebr":
                var segments: [Segment] = []
                var previous: Point?
                let bridgesGaps = entry.style == "style_line"
                for p in points {
                    guard let value = p.value.number, let i = index(p) else {
                        if !bridgesGaps { previous = nil }
                        continue
                    }
                    let current = Point(index: i, value: value, color: p.color ?? entry.options["color"]?.text)
                    if let old = previous, i > old.index, bridgesGaps || i == old.index + 1 {
                        segments.append(Segment(first: old, last: current))
                    }
                    previous = current
                }
                let dash: [Double]
                switch entry.options["linestyle"]?.text {
                case "dashed", "linestyle_dashed": dash = [5, 3]
                case "dotted", "linestyle_dotted": dash = [1, 3]
                default: dash = []
                }
                lines.append(Series(id: entry.id, title: entry.title, segments: segments,
                    width: entry.options["linewidth"]?.number ?? 1, dash: dash,
                    stepped: entry.style.hasPrefix("style_stepline")))
            case "fill":
                let targets = entry.fillTargets
                let first = targets.first.flatMap { fillTargets[$0] }
                let second = targets.dropFirst().first.flatMap { fillTargets[$0] }
                let gradient = entry.options["gradient"]?.bool == true
                if !targets.isEmpty && (first == nil || second == nil) {
                    unsupported.insert("fill anchors: " + entry.title)
                    continue
                }
                var strips: [GradientStrip] = []
                var previous: GradientSample?
                for p in points {
                    let firstValue = first?[p.timestampMS]
                    let secondValue = second?[p.timestampMS]
                    if !targets.isEmpty && (firstValue == nil || secondValue == nil) {
                        previous = nil
                        continue
                    }
                    let solid = p.color ?? entry.options["color"]?.text
                    guard let top = gradient ? p.options["top_value"]?.number : firstValue,
                          let bottom = gradient ? p.options["bottom_value"]?.number : secondValue,
                          let topColor = gradient ? p.options["top_color"]?.text : solid,
                          let bottomColor = gradient ? p.options["bottom_color"]?.text : solid,
                          let i = index(p) else { previous = nil; continue }
                    let current = GradientSample(index: i, top: top, bottom: bottom,
                                                 topColor: topColor, bottomColor: bottomColor)
                    if let old = previous, i == old.index + 1 {
                        strips.append(GradientStrip(first: old, last: current))
                    }
                    previous = current
                }
                gradients.append(GradientSeries(id: entry.id, title: entry.title, strips: strips))
            case "style_histogram", "style_columns", "style_circles":
                let values = points.compactMap { p -> Point? in
                    guard let value = p.value.number, let i = index(p) else { return nil }
                    return Point(index: i, value: value, color: p.color ?? entry.options["color"]?.text)
                }
                let series = Histogram(title: entry.title, points: values,
                    baseline: entry.options["histbase"]?.number ?? 0,
                    width: entry.options["linewidth"]?.number ?? 1)
                if entry.style == "style_circles" { circles.append(series) }
                else { histograms.append(series) }
            case "hline":
                if let value = points.first?.value.number {
                    levels.append(Level(value: value, color: entry.options["color"]?.text))
                }
            case "char":
                for p in points where p.isSignal {
                    guard let i = index(p), let text = p.glyph ?? entry.options["char"]?.text else { continue }
                    let location = (p.location ?? entry.options["location"]?.text ?? "").lowercased()
                    guard location == "top" || location == "bottom" else {
                        unsupported.insert("char location: " + entry.title)
                        continue
                    }
                    glyphs.append(PositionedGlyph(index: i, text: text,
                        color: p.color ?? entry.options["color"]?.text, location: location))
                }
            case "barcolor":
                for p in points {
                    guard let paint = p.value.text ?? (p.isSignal ? p.color : nil), let i = index(p),
                          candleValues.indices.contains(i), candleValues[i].count == 4 else { continue }
                    let values = candleValues[i]
                    paintedCandles.append(PaintedCandle(index: i, open: values[0], high: values[1],
                        low: values[2], close: values[3], bodyColor: paint, wickColor: paint, borderColor: paint))
                }
            case "candle":
                for p in points {
                    guard let values = p.value.items, values.count == 4,
                          let o = values[0].number, let h = values[1].number,
                          let l = values[2].number, let c = values[3].number,
                          let i = index(p) else { continue }
                    paintedCandles.append(PaintedCandle(index:i, open:o, high:h, low:l, close:c,
                        bodyColor:p.color ?? entry.options["color"]?.text,
                        wickColor:p.options["wickcolor"]?.text ?? entry.options["wickcolor"]?.text,
                        borderColor:p.options["bordercolor"]?.text ?? entry.options["bordercolor"]?.text))
                }
            case "shape":
                for p in points {
                    guard let value = p.value.number else { continue }
                    let location = (p.location ?? entry.options["location"]?.text)?.lowercased()
                    guard location == "absolute" || location == "location_absolute" || location == "location.absolute" else {
                        unsupported.insert("shape location: " + entry.title)
                        continue
                    }
                    guard let i = index(p) else { continue }
                    let shape = (p.options["shape"]?.text ?? entry.options["shape"]?.text ?? "").lowercased()
                    let paint = p.color ?? entry.options["color"]?.text
                    switch shape {
                    case "shape_xcross", "xcross", "shape_cross", "cross":
                        markers.append(AbsoluteMarker(id:entry.id,index:i,value:value,shape:shape,color:paint))
                    case "shape_label_up", "shape_label_down", "shape_labelup", "labelup", "shape_labeldown", "labeldown":
                        labels.append(Label(index:i,value:value,
                            text:p.text ?? entry.options["text"]?.text ?? "",
                            style:shape.hasSuffix("up") ? "label_up" : "label_down",
                            color:paint,textColor:p.options["textcolor"]?.text ?? entry.options["textcolor"]?.text,
                            size:p.options["size"]?.text ?? entry.options["size"]?.text))
                    default: unsupported.insert("shape style: " + entry.title)
                    }
                }
            default:
                // Ordinary indicators continue through the existing native adapter.
                // Never silently treat an unknown visual as a supported signal.
                unsupported.insert(entry.style)
            }
        }
        self.tables = tables
        self.levels = levels
        self.glyphs = glyphs
        self.circles = circles
        self.paintedCandles = paintedCandles
        self.labels = labels
        self.histograms = histograms
        self.lines = lines
        self.gradients = gradients
        self.markers = markers
        self.unsupported = unsupported.sorted()
        self.unmatchedTimestamps = unmatched.sorted()
    }
}
