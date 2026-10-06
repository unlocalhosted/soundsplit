#!/usr/bin/env swift
// Generates Sources/App/Design/Icons.generated.swift from Resources/Icons/*.svg,
// and refreshes the inline icon block in docs/icons/preview.html when that sheet exists.
//
//   swift scripts/gen-icons.swift
//
// Supported SVG subset (see docs/icons/README.md): one <svg viewBox="0 0 24 24">, children
// <path>, <line>, <polyline>, <polygon>, <circle>, <ellipse>, <rect> (rx/ry), each with a
// unique id. Paint is fill and/or stroke, inherited from the root. stroke-dasharray is kept.
// Transforms, groups, styles and units are rejected so the sources stay hand-authored.
// Arcs (A/a), quadratics and smooth curves are converted to cubic béziers.
// Output is deterministic: files are sorted and numbers rounded to 1e-4.
//
// Glass layer sources (Resources/Icons/Glass/*.svg, written by scripts/gen-glass-sources.mjs) use a
// second, equally strict schema: viewBox "0 0 48 48", data-material="glass", one level of
// <g id> parts (data-anchor, data-tint, data-sees) holding <path>/<circle>/<ellipse> layers with
// data-layer = body | tube | detail | highlight | shadow. They are scaled onto the 24 grid. Every
// icon except the menu-bar templates must have one, and every Glass source must name an icon.

import Foundation

// MARK: - Model

enum Seg: Equatable {
    case move(Double, Double)
    case line(Double, Double)
    case cubic(Double, Double, Double, Double, Double, Double)
    case close
}

struct Part {
    let id: String
    let fill: Bool
    let stroke: Bool
    let dash: [Double]
    let segs: [Seg]
}

struct IconSource {
    let name: String   // file stem, e.g. "device-headphones"
    let title: String
    let parts: [Part]
    let svg: String    // raw source, for preview.html
}

struct GenError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

// MARK: - XML

final class SVGReader: NSObject, XMLParserDelegate {
    struct Element { let name: String; let attrs: [String: String] }
    var root: [String: String]?
    var elements: [Element] = []
    var title = ""
    private var depth = 0
    private var inTitle = false
    var failure: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        depth += 1
        if depth == 1 {
            guard name == "svg" else { failure = "root must be <svg>"; parser.abortParsing(); return }
            root = attributes
        } else if depth == 2 {
            if name == "title" { inTitle = true } else if name == "desc" { } else { elements.append(Element(name: name, attrs: attributes)) }
        } else if !inTitle {
            failure = "nested element <\(name)>: groups are not allowed"; parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "title" { inTitle = false }
        depth -= 1
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTitle { title += string }
    }
}

// MARK: - Path data

struct PathScanner {
    private let chars: [Character]
    private var i = 0
    init(_ s: String) { chars = Array(s) }

    mutating func skipSeparators() {
        while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" || chars[i] == "\r" { i += 1 }
    }

    var atEnd: Bool { mutating get { skipSeparators(); return i >= chars.count } }

    mutating func command() -> Character? {
        skipSeparators()
        guard i < chars.count, chars[i].isLetter, chars[i] != "e", chars[i] != "E" else { return nil }
        defer { i += 1 }
        return chars[i]
    }

    mutating func peekIsNumber() -> Bool {
        skipSeparators()
        guard i < chars.count else { return false }
        let c = chars[i]
        return c.isNumber || c == "-" || c == "+" || c == "."
    }

    mutating func number() throws -> Double {
        skipSeparators()
        var s = ""
        var seenDot = false, seenExp = false
        if i < chars.count, chars[i] == "-" || chars[i] == "+" { s.append(chars[i]); i += 1 }
        while i < chars.count {
            let c = chars[i]
            if c.isNumber { s.append(c) }
            else if c == "." && !seenDot && !seenExp { seenDot = true; s.append(c) }
            else if (c == "e" || c == "E") && !seenExp {
                seenExp = true; s.append(c)
                if i + 1 < chars.count, chars[i + 1] == "-" || chars[i + 1] == "+" { i += 1; s.append(chars[i]) }
            } else { break }
            i += 1
        }
        guard let v = Double(s) else { throw GenError("bad number near index \(i)") }
        return v
    }

    mutating func flag() throws -> Bool {
        skipSeparators()
        guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { throw GenError("bad arc flag near index \(i)") }
        defer { i += 1 }
        return chars[i] == "1"
    }
}

/// Converts one SVG elliptical arc (endpoint form) to cubic béziers, per SVG 1.1 §F.6.
func arcToCubics(x1: Double, y1: Double, rx rxIn: Double, ry ryIn: Double, phiDeg: Double,
                 largeArc: Bool, sweep: Bool, x2: Double, y2: Double) -> [Seg] {
    if x1 == x2 && y1 == y2 { return [] }
    var rx = abs(rxIn), ry = abs(ryIn)
    if rx == 0 || ry == 0 { return [.line(x2, y2)] }
    let phi = phiDeg * .pi / 180
    let cosP = cos(phi), sinP = sin(phi)
    let dx = (x1 - x2) / 2, dy = (y1 - y2) / 2
    let x1p = cosP * dx + sinP * dy
    let y1p = -sinP * dx + cosP * dy
    let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
    if lambda > 1 { let s = lambda.squareRoot(); rx *= s; ry *= s }
    let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
    let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
    var coef = (max(0, num / den)).squareRoot()
    if largeArc == sweep { coef = -coef }
    let cxp = coef * rx * y1p / ry
    let cyp = -coef * ry * x1p / rx
    let cx = cosP * cxp - sinP * cyp + (x1 + x2) / 2
    let cy = sinP * cxp + cosP * cyp + (y1 + y2) / 2

    func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
        let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a
    }
    let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if !sweep && delta > 0 { delta -= 2 * .pi }
    if sweep && delta < 0 { delta += 2 * .pi }

    let n = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
    let step = delta / Double(n)
    let k = 4.0 / 3.0 * tan(step / 4)
    var out: [Seg] = []
    var t = theta1
    func point(_ a: Double) -> (Double, Double) {
        let ex = rx * cos(a), ey = ry * sin(a)
        return (cosP * ex - sinP * ey + cx, sinP * ex + cosP * ey + cy)
    }
    func deriv(_ a: Double) -> (Double, Double) {
        let ex = -rx * sin(a), ey = ry * cos(a)
        return (cosP * ex - sinP * ey, sinP * ex + cosP * ey)
    }
    for idx in 0..<n {
        let t2 = t + step
        let p1 = point(t), p2 = idx == n - 1 ? (x2, y2) : point(t2)
        let d1 = deriv(t), d2 = deriv(t2)
        out.append(.cubic(p1.0 + k * d1.0, p1.1 + k * d1.1, p2.0 - k * d2.0, p2.1 - k * d2.1, p2.0, p2.1))
        t = t2
    }
    return out
}

func parsePathData(_ d: String) throws -> [Seg] {
    var sc = PathScanner(d)
    var segs: [Seg] = []
    var cx = 0.0, cy = 0.0          // current point
    var sx = 0.0, sy = 0.0          // subpath start
    var lastCubicCtrl: (Double, Double)?
    var lastQuadCtrl: (Double, Double)?
    var cmd: Character?

    while !sc.atEnd {
        if let c = sc.command() { cmd = c } else if cmd == nil { throw GenError("path must start with a command") }
        guard let c = cmd else { break }
        let rel = c.isLowercase
        let ox = rel ? cx : 0, oy = rel ? cy : 0
        var nextCubic: (Double, Double)?
        var nextQuad: (Double, Double)?
        switch c.uppercased() {
        case "M":
            let x = try sc.number() + ox, y = try sc.number() + oy
            segs.append(.move(x, y)); cx = x; cy = y; sx = x; sy = y
            cmd = rel ? "l" : "L"   // subsequent pairs are implicit lineto
        case "L":
            let x = try sc.number() + ox, y = try sc.number() + oy
            segs.append(.line(x, y)); cx = x; cy = y
        case "H":
            let x = try sc.number() + ox
            segs.append(.line(x, cy)); cx = x
        case "V":
            let y = try sc.number() + oy
            segs.append(.line(cx, y)); cy = y
        case "C":
            let x1 = try sc.number() + ox, y1 = try sc.number() + oy
            let x2 = try sc.number() + ox, y2 = try sc.number() + oy
            let x = try sc.number() + ox, y = try sc.number() + oy
            segs.append(.cubic(x1, y1, x2, y2, x, y)); cx = x; cy = y; nextCubic = (x2, y2)
        case "S":
            let (x1, y1) = lastCubicCtrl.map { (2 * cx - $0.0, 2 * cy - $0.1) } ?? (cx, cy)
            let x2 = try sc.number() + ox, y2 = try sc.number() + oy
            let x = try sc.number() + ox, y = try sc.number() + oy
            segs.append(.cubic(x1, y1, x2, y2, x, y)); cx = x; cy = y; nextCubic = (x2, y2)
        case "Q", "T":
            let q: (Double, Double)
            if c.uppercased() == "Q" { q = (try sc.number() + ox, try sc.number() + oy) }
            else { q = lastQuadCtrl.map { (2 * cx - $0.0, 2 * cy - $0.1) } ?? (cx, cy) }
            let x = try sc.number() + ox, y = try sc.number() + oy
            segs.append(.cubic(cx + 2 / 3 * (q.0 - cx), cy + 2 / 3 * (q.1 - cy), x + 2 / 3 * (q.0 - x), y + 2 / 3 * (q.1 - y), x, y))
            cx = x; cy = y; nextQuad = q
        case "A":
            let rx = try sc.number(), ry = try sc.number(), phi = try sc.number()
            let large = try sc.flag(), sweep = try sc.flag()
            let x = try sc.number() + ox, y = try sc.number() + oy
            segs += arcToCubics(x1: cx, y1: cy, rx: rx, ry: ry, phiDeg: phi, largeArc: large, sweep: sweep, x2: x, y2: y)
            cx = x; cy = y
        case "Z":
            segs.append(.close); cx = sx; cy = sy
            cmd = nil
        default:
            throw GenError("unsupported path command \(c)")
        }
        lastCubicCtrl = nextCubic
        lastQuadCtrl = nextQuad
        if cmd == nil, !sc.atEnd, sc.peekIsNumber() { throw GenError("numbers after Z") }
    }
    return segs
}

// MARK: - Basic shapes

func num(_ attrs: [String: String], _ key: String, default def: Double? = nil) throws -> Double {
    guard let s = attrs[key] else {
        if let def { return def }
        throw GenError("missing attribute \(key)")
    }
    guard let v = Double(s) else { throw GenError("attribute \(key)=\"\(s)\" must be a plain number") }
    return v
}

func ellipseSegs(cx: Double, cy: Double, rx: Double, ry: Double) -> [Seg] {
    // Start at the top, run clockwise (screen coordinates) so trim draws like a clock hand.
    var segs: [Seg] = [.move(cx, cy - ry)]
    segs += arcToCubics(x1: cx, y1: cy - ry, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: cx + rx, y2: cy)
    segs += arcToCubics(x1: cx + rx, y1: cy, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: cx, y2: cy + ry)
    segs += arcToCubics(x1: cx, y1: cy + ry, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: cx - rx, y2: cy)
    segs += arcToCubics(x1: cx - rx, y1: cy, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: cx, y2: cy - ry)
    segs.append(.close)
    return segs
}

func rectSegs(x: Double, y: Double, w: Double, h: Double, rx rxIn: Double?, ry ryIn: Double?) -> [Seg] {
    var rx = rxIn ?? ryIn ?? 0, ry = ryIn ?? rxIn ?? 0
    rx = min(rx, w / 2); ry = min(ry, h / 2)
    if rx == 0 || ry == 0 {
        return [.move(x, y), .line(x + w, y), .line(x + w, y + h), .line(x, y + h), .close]
    }
    // Start at the top edge after the top-left corner, clockwise.
    var s: [Seg] = [.move(x + rx, y), .line(x + w - rx, y)]
    s += arcToCubics(x1: x + w - rx, y1: y, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: x + w, y2: y + ry)
    s.append(.line(x + w, y + h - ry))
    s += arcToCubics(x1: x + w, y1: y + h - ry, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: x + w - rx, y2: y + h)
    s.append(.line(x + rx, y + h))
    s += arcToCubics(x1: x + rx, y1: y + h, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: x, y2: y + h - ry)
    s.append(.line(x, y + ry))
    s += arcToCubics(x1: x, y1: y + ry, rx: rx, ry: ry, phiDeg: 0, largeArc: false, sweep: true, x2: x + rx, y2: y)
    s.append(.close)
    return s
}

func pointsSegs(_ s: String, close: Bool) throws -> [Seg] {
    var sc = PathScanner(s)
    var pts: [(Double, Double)] = []
    while !sc.atEnd { pts.append((try sc.number(), try sc.number())) }
    guard let first = pts.first else { throw GenError("empty points") }
    var segs: [Seg] = [.move(first.0, first.1)]
    for p in pts.dropFirst() { segs.append(.line(p.0, p.1)) }
    if close { segs.append(.close) }
    return segs
}

// MARK: - Loading

let allowedAttrs: Set<String> = [
    "id", "d", "x", "y", "width", "height", "rx", "ry", "cx", "cy", "r", "x1", "y1", "x2", "y2", "points",
    "fill", "stroke", "stroke-dasharray", "stroke-width", "stroke-linecap", "stroke-linejoin",
]

func load(_ url: URL) throws -> IconSource {
    let name = url.deletingPathExtension().lastPathComponent
    let data = try Data(contentsOf: url)
    let reader = SVGReader()
    let parser = XMLParser(data: data)
    parser.delegate = reader
    guard parser.parse(), reader.failure == nil, let root = reader.root else {
        throw GenError("\(name): \(reader.failure ?? parser.parserError?.localizedDescription ?? "parse failed")")
    }
    guard root["viewBox"] == "0 0 24 24" else { throw GenError("\(name): viewBox must be \"0 0 24 24\"") }
    guard root["stroke-width"] == "1.5", root["stroke-linecap"] == "round", root["stroke-linejoin"] == "round" else {
        throw GenError("\(name): root must set stroke-width=1.5, round caps and joins")
    }
    let rootFill = root["fill"] ?? "black", rootStroke = root["stroke"] ?? "none"
    var ids = Set<String>()
    var parts: [Part] = []
    for el in reader.elements {
        for key in el.attrs.keys where !allowedAttrs.contains(key) {
            throw GenError("\(name): <\(el.name)> attribute \(key) is not allowed")
        }
        guard let id = el.attrs["id"], !id.isEmpty else { throw GenError("\(name): every <\(el.name)> needs an id") }
        guard ids.insert(id).inserted else { throw GenError("\(name): duplicate id \(id)") }
        if let w = el.attrs["stroke-width"], w != "1.5" { throw GenError("\(name)#\(id): stroke-width must stay 1.5") }
        let a = el.attrs
        let segs: [Seg]
        switch el.name {
        case "path": segs = try parsePathData(a["d"] ?? "")
        case "line": segs = [.move(try num(a, "x1"), try num(a, "y1")), .line(try num(a, "x2"), try num(a, "y2"))]
        case "polyline": segs = try pointsSegs(a["points"] ?? "", close: false)
        case "polygon": segs = try pointsSegs(a["points"] ?? "", close: true)
        case "circle":
            let r = try num(a, "r")
            segs = ellipseSegs(cx: try num(a, "cx", default: 0), cy: try num(a, "cy", default: 0), rx: r, ry: r)
        case "ellipse":
            segs = ellipseSegs(cx: try num(a, "cx", default: 0), cy: try num(a, "cy", default: 0), rx: try num(a, "rx"), ry: try num(a, "ry"))
        case "rect":
            segs = rectSegs(x: try num(a, "x", default: 0), y: try num(a, "y", default: 0),
                            w: try num(a, "width"), h: try num(a, "height"),
                            rx: a["rx"].flatMap(Double.init), ry: a["ry"].flatMap(Double.init))
        default:
            throw GenError("\(name): element <\(el.name)> is not supported")
        }
        let fill = (a["fill"] ?? rootFill) != "none"
        let stroke = (a["stroke"] ?? rootStroke) != "none"
        guard fill || stroke else { throw GenError("\(name)#\(id): paints nothing") }
        let dash = try (a["stroke-dasharray"]).map { s -> [Double] in
            var sc = PathScanner(s); var out: [Double] = []
            while !sc.atEnd { out.append(try sc.number()) }
            return out
        } ?? []
        parts.append(Part(id: id, fill: fill, stroke: stroke, dash: dash, segs: segs))
    }
    guard !parts.isEmpty else { throw GenError("\(name): no parts") }
    return IconSource(name: name, title: reader.title.trimmingCharacters(in: .whitespacesAndNewlines), parts: parts,
                      svg: String(decoding: data, as: UTF8.self))
}

// MARK: - Glass sources

struct GlassLayerSource {
    let kind: String          // body | tube | detail | highlight | shadow
    let width: Double?        // tube / highlight, in 24-grid units
    let tone: String?         // detail
    let segs: [Seg]
}

struct GlassPartSource {
    let id: String
    let anchor: (Double, Double)?
    let tint: String          // accent | secondary | none
    let sees: String?
    let layers: [GlassLayerSource]
}

struct GlassSource {
    let name: String
    let parts: [GlassPartSource]
}

final class GlassReader: NSObject, XMLParserDelegate {
    struct Group { let attrs: [String: String]; var layers: [(String, [String: String])] = [] }
    var root: [String: String]?
    var groups: [Group] = []
    private var depth = 0
    private var inTitle = false
    var failure: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        depth += 1
        func fail(_ m: String) { failure = m; parser.abortParsing() }
        switch depth {
        case 1:
            guard name == "svg" else { return fail("root must be <svg>") }
            root = attributes
        case 2:
            if name == "title" { inTitle = true }
            else if name == "g" { groups.append(Group(attrs: attributes)) }
            else { fail("top-level <\(name)>: only <title> and <g> parts are allowed") }
        case 3:
            guard !inTitle else { return }
            guard ["path", "circle", "ellipse"].contains(name), !groups.isEmpty else { return fail("<\(name)> is not a layer element") }
            groups[groups.count - 1].layers.append((name, attributes))
        default:
            fail("<\(name)> nested too deep")
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "title" { inTitle = false }
        depth -= 1
    }
}

func scaled(_ segs: [Seg], by k: Double) -> [Seg] {
    segs.map {
        switch $0 {
        case let .move(x, y): .move(x * k, y * k)
        case let .line(x, y): .line(x * k, y * k)
        case let .cubic(a, b, c, d, e, f): .cubic(a * k, b * k, c * k, d * k, e * k, f * k)
        case .close: .close
        }
    }
}

func loadGlass(_ url: URL) throws -> GlassSource {
    let name = url.deletingPathExtension().lastPathComponent
    let reader = GlassReader()
    let parser = XMLParser(data: try Data(contentsOf: url))
    parser.delegate = reader
    guard parser.parse(), reader.failure == nil, let root = reader.root else {
        throw GenError("Glass/\(name): \(reader.failure ?? parser.parserError?.localizedDescription ?? "parse failed")")
    }
    guard root["viewBox"] == "0 0 48 48", root["data-material"] == "glass" else {
        throw GenError("Glass/\(name): root needs viewBox=\"0 0 48 48\" and data-material=\"glass\"")
    }
    let k = 0.5   // 48 grid -> 24 grid
    let groupAttrs: Set<String> = ["id", "data-anchor", "data-tint", "data-sees"]
    var ids = Set<String>()
    var parts: [GlassPartSource] = []
    for g in reader.groups {
        for key in g.attrs.keys where !groupAttrs.contains(key) { throw GenError("Glass/\(name): <g> attribute \(key) is not allowed") }
        guard let id = g.attrs["id"], !id.isEmpty else { throw GenError("Glass/\(name): every part needs an id") }
        guard ids.insert(id).inserted else { throw GenError("Glass/\(name): duplicate part \(id)") }
        let tint = g.attrs["data-tint"] ?? "accent"
        guard ["accent", "secondary", "none"].contains(tint) else { throw GenError("Glass/\(name)#\(id): bad data-tint \(tint)") }
        var anchor: (Double, Double)?
        if let a = g.attrs["data-anchor"] {
            var sc = PathScanner(a)
            anchor = (try sc.number() * k, try sc.number() * k)
            guard sc.atEnd else { throw GenError("Glass/\(name)#\(id): data-anchor must be \"x y\"") }
        }
        guard !g.layers.isEmpty else { throw GenError("Glass/\(name)#\(id): empty part") }
        var layers: [GlassLayerSource] = []
        for (el, a) in g.layers {
            guard let kind = a["data-layer"] else { throw GenError("Glass/\(name)#\(id): <\(el)> needs data-layer") }
            var allowed: Set<String> = ["data-layer"]
            switch el {
            case "path": allowed.insert("d")
            case "circle": allowed.formUnion(["cx", "cy", "r"])
            default: allowed.formUnion(["cx", "cy", "rx", "ry"])
            }
            switch kind {
            case "tube", "highlight": allowed.insert("stroke-width")
            case "detail": allowed.insert("data-tone")
            case "body", "shadow": break
            default: throw GenError("Glass/\(name)#\(id): unknown data-layer \(kind)")
            }
            for key in a.keys where !allowed.contains(key) { throw GenError("Glass/\(name)#\(id): \(kind) <\(el)> attribute \(key) is not allowed") }
            if kind == "shadow", el != "ellipse" { throw GenError("Glass/\(name)#\(id): shadow must be an <ellipse>") }
            let width = try a["stroke-width"].map { s -> Double in
                guard let v = Double(s), v > 0 else { throw GenError("Glass/\(name)#\(id): bad stroke-width \(s)") }
                return v * k
            }
            if kind == "tube" || kind == "highlight", width == nil { throw GenError("Glass/\(name)#\(id): \(kind) needs stroke-width") }
            let tone = a["data-tone"]
            if kind == "detail" {
                guard let tone, ["ink", "amber", "accent"].contains(tone) else { throw GenError("Glass/\(name)#\(id): detail needs data-tone ink|amber|accent") }
            }
            let segs: [Seg]
            switch el {
            case "path": segs = try parsePathData(a["d"] ?? "")
            case "circle":
                let r = try num(a, "r")
                segs = ellipseSegs(cx: try num(a, "cx", default: 0), cy: try num(a, "cy", default: 0), rx: r, ry: r)
            default:
                segs = ellipseSegs(cx: try num(a, "cx", default: 0), cy: try num(a, "cy", default: 0), rx: try num(a, "rx"), ry: try num(a, "ry"))
            }
            layers.append(GlassLayerSource(kind: kind, width: width, tone: tone, segs: scaled(segs, by: k)))
        }
        parts.append(GlassPartSource(id: id, anchor: anchor, tint: tint, sees: g.attrs["data-sees"], layers: layers))
    }
    for p in parts {
        if let s = p.sees {
            guard ids.contains(s), s != p.id else { throw GenError("Glass/\(name)#\(p.id): data-sees \(s) is not another part") }
        }
    }
    guard !parts.isEmpty else { throw GenError("Glass/\(name): no parts") }
    return GlassSource(name: name, parts: parts)
}

func emitSegs(_ segs: [Seg], indent: String) -> String {
    var o = ""
    for s in segs {
        switch s {
        case let .move(x, y): o += "\(indent).move(\(fmt(x)), \(fmt(y))),\n"
        case let .line(x, y): o += "\(indent).line(\(fmt(x)), \(fmt(y))),\n"
        case let .cubic(a, b, c, d, e, f): o += "\(indent).curve(\(fmt(a)), \(fmt(b)), \(fmt(c)), \(fmt(d)), \(fmt(e)), \(fmt(f))),\n"
        case .close: o += "\(indent).close,\n"
        }
    }
    return o
}

func emitGlass(_ icons: [IconSource], _ glass: [GlassSource]) -> String {
    var o = "\n/// Layered Glass geometry (Resources/Icons/Glass). Menu-bar templates have none: they stay monochrome.\nextension Icon {\n    var glass: GlassGlyph? {\n        switch self {\n"
    let names = Set(glass.map(\.name))
    for icon in icons {
        o += names.contains(icon.name) ? "        case .\(camel(icon.name)): GlassGeometry.\(camel(icon.name))\n" : "        case .\(camel(icon.name)): nil\n"
    }
    o += "        }\n    }\n}\n\nprivate enum GlassGeometry {\n"
    for g in glass {
        o += "    static let \(camel(g.name)) = GlassGlyph(parts: [\n"
        for p in g.parts {
            let anchor = p.anchor.map { "CGPoint(x: \(fmt($0.0)), y: \(fmt($0.1)))" } ?? "nil"
            let sees = p.sees.map(swiftString) ?? "nil"
            o += "        GlassPart(id: \(swiftString(p.id)), anchor: \(anchor), tint: .\(p.tint), sees: \(sees), layers: [\n"
            for l in p.layers {
                let kind: String
                switch l.kind {
                case "tube": kind = ".tube(width: \(fmt(l.width!)))"
                case "highlight": kind = ".highlight(width: \(fmt(l.width!)))"
                case "detail": kind = ".detail(.\(l.tone!))"
                default: kind = ".\(l.kind)"
                }
                o += "            GlassLayer(kind: \(kind), elements: [\n" + emitSegs(l.segs, indent: "                ") + "            ]),\n"
            }
            o += "        ]),\n"
        }
        o += "    ])\n"
    }
    return o + "}\n"
}

// MARK: - Emitting

func fmt(_ v: Double) -> String {
    var r = (v * 10_000).rounded() / 10_000
    if r == 0 { r = 0 }   // no "-0"
    var s = String(format: "%.4f", r)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s
}

func camel(_ s: String) -> String {
    let words = s.split(separator: "-")
    return words.enumerated().map { i, w in i == 0 ? String(w) : w.prefix(1).uppercased() + w.dropFirst() }.joined()
}

func swiftString(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

func emit(_ icons: [IconSource]) -> String {
    var o = ""
    o += """
    // Generated by scripts/gen-icons.swift from Resources/Icons/*.svg. Do not edit by hand:
    // change the SVG, then run `swift scripts/gen-icons.swift`. Rules: docs/icons/README.md.

    import AppKit
    import SwiftUI

    /// SoundSplit's domain glyphs (docs/icons/CONCEPTS.md). SF Symbols stay for generic chrome.
    enum Icon: String, CaseIterable, Sendable {

    """
    for icon in icons {
        o += "    /// \(icon.title)\n"
        o += "    case \(camel(icon.name)) = \(swiftString(icon.name))\n"
    }
    o += """

        /// Plain-language name, for accessibility labels.
        var title: String {
            switch self {

    """
    for icon in icons { o += "        case .\(camel(icon.name)): \(swiftString(icon.title))\n" }
    o += """
            }
        }

        /// Parts in drawing order. Ids are stable (`wave-1`, `path`, `shackle`…) so motion can target them.
        var parts: [IconPart] {
            switch self {

    """
    for icon in icons { o += "        case .\(camel(icon.name)): IconGeometry.\(camel(icon.name))\n" }
    o += """
            }
        }

        func part(_ id: String) -> IconPart? { parts.first { $0.id == id } }
    }

    private enum IconGeometry {

    """
    for icon in icons {
        o += "    static let \(camel(icon.name)): [IconPart] = [\n"
        for p in icon.parts {
            let paint = p.fill && p.stroke ? ".fillAndStroke" : p.fill ? ".fill" : ".stroke"
            let dash = p.dash.isEmpty ? "" : ", dash: [\(p.dash.map(fmt).joined(separator: ", "))]"
            o += "        IconPart(id: \(swiftString(p.id)), paint: \(paint)\(dash), elements: [\n"
            for s in p.segs {
                switch s {
                case let .move(x, y): o += "            .move(\(fmt(x)), \(fmt(y))),\n"
                case let .line(x, y): o += "            .line(\(fmt(x)), \(fmt(y))),\n"
                case let .cubic(a, b, c, d, e, f):
                    o += "            .curve(\(fmt(a)), \(fmt(b)), \(fmt(c)), \(fmt(d)), \(fmt(e)), \(fmt(f))),\n"
                case .close: o += "            .close,\n"
                }
            }
            o += "        ]),\n"
        }
        o += "    ]\n"
    }
    o += "}\n"
    o += runtime
    return o
}

// Hand-written runtime, emitted verbatim so the generated file is self-contained.
let runtime = #"""

// MARK: - Runtime

/// One drawing command on the 24 × 24 grid.
enum IconElement: Sendable, Equatable {
    case move(CGFloat, CGFloat)
    case line(CGFloat, CGFloat)
    case curve(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    case close
}

/// A separately animatable piece of an icon.
struct IconPart: Sendable, Identifiable, Equatable {
    enum Paint: Sendable { case stroke, fill, fillAndStroke }

    let id: String
    let paint: Paint
    /// Dash pattern in grid units; empty means solid.
    var dash: [CGFloat] = []
    let elements: [IconElement]

    /// The part's centre line (strokes) or outline (fills), mapped from the 24-grid into `rect`.
    func path(in rect: CGRect) -> Path {
        let t = IconGrid.transform(into: rect)
        var path = Path()
        for e in elements {
            switch e {
            case let .move(x, y): path.move(to: CGPoint(x: x, y: y).applying(t))
            case let .line(x, y): path.addLine(to: CGPoint(x: x, y: y).applying(t))
            case let .curve(x1, y1, x2, y2, x, y):
                path.addCurve(to: CGPoint(x: x, y: y).applying(t),
                              control1: CGPoint(x: x1, y: y1).applying(t),
                              control2: CGPoint(x: x2, y: y2).applying(t))
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

enum IconGrid {
    static let size: CGFloat = 24
    /// Stroke weight at the 24-pt master.
    static let masterLineWidth: CGFloat = 1.5

    /// Uniform scale of the 24-grid into the largest centred square in `rect`.
    static func transform(into rect: CGRect) -> CGAffineTransform {
        let side = min(rect.width, rect.height)
        let s = side / size
        return CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2).scaledBy(x: s, y: s)
    }
}

/// Optical weight on top of the size-based stroke. `.regular` is the master.
enum IconWeight: CaseIterable, Sendable {
    case light, regular, bold

    var multiplier: CGFloat {
        switch self {
        case .light: 0.75
        case .regular: 1
        case .bold: 1.3
        }
    }
}

extension Icon {
    /// Stroke width in points for an icon drawn `size` points tall.
    ///
    /// Strokes scale sub-linearly (`size^0.6`) so small icons don't go hairline and large ones
    /// don't go heavy: 13 pt → 1.04, 16 → 1.18, 24 → 1.5, 64 → 2.7 before snapping.
    /// Up to 32 pt the width snaps to whole device pixels (minimum 1 px) so edges land crisp.
    static func lineWidth(forSize size: CGFloat, weight: IconWeight = .regular, displayScale: CGFloat = 2) -> CGFloat {
        let ideal = IconGrid.masterLineWidth * pow(max(size, 1) / IconGrid.size, 0.6) * weight.multiplier
        guard size <= 32, displayScale > 0 else { return ideal }
        return max(1, (ideal * displayScale).rounded()) / displayScale
    }
}

/// Draws an icon, or one named part of it, as fillable geometry: strokes are expanded at
/// `lineWidth` (points) with round caps and joins and unioned with the filled parts, so the
/// result is filled with a single style. `trimEnd` draws strokes on (0 → 1); filled parts are
/// points and show whenever `trimEnd > 0` (animate them with scale or opacity instead).
///
/// Pass `displayScale` to keep axis-aligned strokes crisp: sources put them on the 1.5 lattice,
/// which lands on whole device pixels at 16 and 24 pt, and an odd-pixel stroke is then nudged
/// by half a pixel so it covers whole pixels instead of straddling two.
struct IconShape: Shape {
    var icon: Icon
    var part: String?
    var lineWidth: CGFloat
    var trimEnd: CGFloat
    var displayScale: CGFloat

    init(_ icon: Icon, part: String? = nil, lineWidth: CGFloat, trimEnd: CGFloat = 1, displayScale: CGFloat = 0) {
        self.icon = icon
        self.part = part
        self.lineWidth = lineWidth
        self.trimEnd = trimEnd
        self.displayScale = displayScale
    }

    var animatableData: CGFloat {
        get { trimEnd }
        set { trimEnd = newValue }
    }

    func path(in frame: CGRect) -> Path {
        var rect = frame
        if displayScale > 0, Int((lineWidth * displayScale).rounded()) % 2 == 1 {
            rect = rect.offsetBy(dx: 0.5 / displayScale, dy: 0.5 / displayScale)
        }
        let scale = min(rect.width, rect.height) / IconGrid.size
        var result = Path()
        for p in icon.parts where part == nil || p.id == part {
            let centreLine = p.path(in: rect)
            var piece = Path()
            if p.paint != .stroke, trimEnd > 0 {
                piece.addPath(centreLine)
            }
            if p.paint != .fill {
                let drawn = trimEnd >= 1 ? centreLine : centreLine.trimmedPath(from: 0, to: max(0, trimEnd))
                let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round,
                                        dash: p.dash.map { $0 * scale })
                piece = piece.isEmpty ? drawn.strokedPath(style) : piece.union(drawn.strokedPath(style))
            }
            result = result.isEmpty ? piece : result.union(piece)
        }
        return result
    }
}

/// An icon at a fixed point size with optically correct stroke weight. Inherits the foreground style.
/// Decorative by default (hidden from VoiceOver); pass `label` when the icon is the only content.
struct IconView: View {
    let icon: Icon
    var size: CGFloat
    var weight: IconWeight
    var label: String?
    @Environment(\.displayScale) private var displayScale

    init(_ icon: Icon, size: CGFloat, weight: IconWeight = .regular, label: String? = nil) {
        self.icon = icon
        self.size = size
        self.weight = weight
        self.label = label
    }

    var body: some View {
        IconShape(icon, lineWidth: Icon.lineWidth(forSize: size, weight: weight, displayScale: displayScale),
                  displayScale: displayScale)
            .frame(width: size, height: size)
            .accessibilityHidden(label == nil)
            .accessibilityLabel(Text(label ?? icon.title))
    }
}

extension Icon {
    /// A monochrome template image for the menu bar. `partOpacity` dims named parts (for example
    /// `["wave-3": 0.25]` to light waves progressively with level); unlisted parts are opaque.
    /// The image is vector: it redraws at the screen's scale with pixel-snapped strokes.
    func templateImage(pointSize: CGFloat = 18, weight: IconWeight = .regular,
                       partOpacity: [String: CGFloat] = [:]) -> NSImage {
        let icon = self
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let deviceScale = max(abs(context.userSpaceToDeviceSpaceTransform.a), 1)
            let width = Icon.lineWidth(forSize: pointSize, weight: weight, displayScale: deviceScale)
            context.setFillColor(NSColor.black.cgColor)
            for part in icon.parts {
                let alpha = partOpacity[part.id] ?? 1
                guard alpha > 0 else { continue }
                let path = IconShape(icon, part: part.id, lineWidth: width, displayScale: deviceScale).path(in: rect)
                context.saveGState()
                context.setAlpha(alpha)
                context.addPath(path.cgPath)
                context.fillPath()
                context.restoreGState()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = title
        return image
    }
}

// MARK: - Glass runtime

/// The Glass rendering of an icon: named parts, each a stack of material layers on the 24 grid.
struct GlassGlyph: Sendable {
    let parts: [GlassPart]
    func part(_ id: String) -> GlassPart? { parts.first { $0.id == id } }
}

/// A separately animatable piece. `anchor` is its pivot for squash, scale and rotation.
struct GlassPart: Sendable, Identifiable {
    /// Which colour the part takes on when sound is present.
    enum Tint: Sendable { case accent, secondary, none }
    let id: String
    let anchor: CGPoint?
    let tint: Tint
    /// Another part seen through this one's glass (lensed; frost blurs it).
    let sees: String?
    let layers: [GlassLayer]
}

enum GlassTone: Sendable { case ink, amber, accent }

struct GlassLayer: Sendable {
    enum Kind: Sendable, Equatable {
        case body, tube(width: CGFloat), detail(GlassTone), highlight(width: CGFloat), shadow
    }
    let kind: Kind
    let elements: [IconElement]

    /// Geometry in grid units (apply the grid transform yourself).
    var gridPath: Path {
        var path = Path()
        for e in elements {
            switch e {
            case let .move(x, y): path.move(to: CGPoint(x: x, y: y))
            case let .line(x, y): path.addLine(to: CGPoint(x: x, y: y))
            case let .curve(x1, y1, x2, y2, x, y):
                path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

"""#

// MARK: - Preview injection

func injectPreview(_ icons: [IconSource], into url: URL) throws {
    guard var html = try? String(contentsOf: url, encoding: .utf8) else { return }
    let begin = "<!-- ICONS:BEGIN (generated by scripts/gen-icons.swift) -->"
    let end = "<!-- ICONS:END -->"
    guard let b = html.range(of: begin), let e = html.range(of: end), b.upperBound <= e.lowerBound else {
        throw GenError("preview.html: missing ICONS markers")
    }
    var block = "\n"
    for icon in icons {
        let body = icon.svg
            .replacingOccurrences(of: "<svg ", with: "<svg data-icon=\"\(icon.name)\" ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        block += body + "\n"
    }
    html.replaceSubrange(b.upperBound..<e.lowerBound, with: block)
    try html.write(to: url, atomically: true, encoding: .utf8)
}

// MARK: - Main

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconDir = root.appendingPathComponent("Resources/Icons")
let output = root.appendingPathComponent("Sources/App/Design/Icons.generated.swift")
let preview = root.appendingPathComponent("docs/icons/preview.html")

do {
    let files = try FileManager.default.contentsOfDirectory(at: iconDir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "svg" }
        .sorted { $0.deletingPathExtension().lastPathComponent < $1.deletingPathExtension().lastPathComponent }
    let icons = try files.map(load)
    let glassDir = iconDir.appendingPathComponent("Glass")
    let glassFiles = try FileManager.default.contentsOfDirectory(at: glassDir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "svg" }
        .sorted { $0.deletingPathExtension().lastPathComponent < $1.deletingPathExtension().lastPathComponent }
    let glass = try glassFiles.map(loadGlass)
    let iconNames = Set(icons.map(\.name)), glassNames = Set(glass.map(\.name))
    for g in glassNames.subtracting(iconNames).sorted() { throw GenError("Glass/\(g).svg names no icon") }
    for i in iconNames.subtracting(glassNames).sorted() where !i.hasPrefix("menubar-") { throw GenError("\(i) has no Glass source") }
    try (emit(icons) + emitGlass(icons, glass)).write(to: output, atomically: true, encoding: .utf8)
    if FileManager.default.fileExists(atPath: preview.path) { try injectPreview(icons, into: preview) }
    print("Generated \(icons.count) icons → \(output.path)")
} catch {
    FileHandle.standardError.write(Data("gen-icons: \(error)\n".utf8))
    exit(1)
}
