import Foundation

/// Visual-only projection of an already-computed Pine frame onto candle indices.
/// Retains the upstream payload; never infers a trend from price or recomputes signals.
struct NativePineVisualProjection {
    struct Point: Equatable {
        let index: Int
        let value: Double
        let color: String?
    }
    struct Segment: Equatable {
        let first: Point
        let last: Point
    }
    struct GradientSample: Equatable {
        let index: Int
        let top: Double
        let bottom: Double
        let topColor: String
        let bottomColor: String
    }
    struct GradientStrip: Equatable {
        let first: GradientSample
        let last: GradientSample
    }
    struct Series {
        let id: String
        let title: String
        let segments: [Segment]
        let width: Double
    }
    struct GradientSeries {
        let id: String
        let title: String
        let strips: [GradientStrip]
    }
    struct AbsoluteMarker: Equatable {
        let id: String
        let index: Int
        let value: Double
        let shape: String?
        let color: String?
    }

    let frame: PinePlotFrame
    let lines: [Series]
    let gradients: [GradientSeries]
    let markers: [AbsoluteMarker]
    /// Diagnostics only. Unmapped visible data must be handled before app activation.
    let unsupported: [String]
    let unmatchedTimestamps: [Int64]

    init(frame: PinePlotFrame, timestampsMS: [Int64]) {
        self.frame = frame
        let indices = Dictionary(timestampsMS.enumerated().map { ($0.element, $0.offset) },
                                 uniquingKeysWith: { first, _ in first })
        var lines: [Series] = []
        var gradients: [GradientSeries] = []
        var markers: [AbsoluteMarker] = []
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
        for entry in frame.entries {
            let points = entry.points
            if entry.isObjectCollection {
                if points.contains(where: { !($0.value.items ?? []).isEmpty }) {
                    unsupported.insert(entry.id)
                }
                continue
            }
            if let display = entry.options["display"]?.text,
               display != "all", !display.contains("pane") { continue }
            if points.contains(where: { ($0.options["offset"]?.number ?? entry.options["offset"]?.number ?? 0) != 0 }) {
                unsupported.insert("offset: " + entry.title)
                continue
            }
            switch entry.style {
            case "style_line", "style_linebr":
                var segments: [Segment] = []
                var previous: Point?
                for p in points {
                    guard let value = p.value.number, let i = index(p) else { previous = nil; continue }
                    let current = Point(index: i, value: value, color: p.color ?? entry.options["color"]?.text)
                    if let old = previous, i == old.index + 1 {
                        segments.append(Segment(first: old, last: current))
                    }
                    previous = current
                }
                lines.append(Series(id: entry.id, title: entry.title, segments: segments,
                                    width: entry.options["linewidth"]?.number ?? 1))
            case "fill" where entry.options["gradient"]?.bool == true:
                var strips: [GradientStrip] = []
                var previous: GradientSample?
                for p in points {
                    guard let top = p.options["top_value"]?.number,
                          let bottom = p.options["bottom_value"]?.number,
                          let topColor = p.options["top_color"]?.text,
                          let bottomColor = p.options["bottom_color"]?.text,
                          let i = index(p) else { previous = nil; continue }
                    let current = GradientSample(index: i, top: top, bottom: bottom,
                                                 topColor: topColor, bottomColor: bottomColor)
                    if let old = previous, i == old.index + 1 {
                        strips.append(GradientStrip(first: old, last: current))
                    }
                    previous = current
                }
                gradients.append(GradientSeries(id: entry.id, title: entry.title, strips: strips))
            case "shape":
                for p in points {
                    guard let value = p.value.number else { continue }
                    let location = p.location ?? entry.options["location"]?.text
                    guard location == "absolute" || location == "location_absolute" || location == "location.absolute" else {
                        unsupported.insert("shape location: " + entry.title)
                        continue
                    }
                    guard let i = index(p) else { continue }
                    markers.append(AbsoluteMarker(id: entry.id, index: i, value: value,
                        shape: p.options["shape"]?.text ?? entry.options["shape"]?.text,
                        color: p.color ?? entry.options["color"]?.text))
                }
            default:
                // Ordinary indicators continue through the existing native adapter.
                // Never silently treat an unknown visual as a supported signal.
                unsupported.insert(entry.style)
            }
        }
        self.lines = lines
        self.gradients = gradients
        self.markers = markers
        self.unsupported = unsupported.sorted()
        self.unmatchedTimestamps = unmatched.sorted()
    }
}
