import AppKit

/// Rebuilds a self-contained drawing before handing it to AppKit's SVG renderer.
enum StaticSVG {
    static let inputLimit = 512 * 1_024
    private static let elements: Set<String> = [
        "svg", "g", "defs", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "text", "tspan", "title", "desc"
    ]
    private static let lengths: Set<String> = [
        "x", "y", "x1", "y1", "x2", "y2", "cx", "cy", "r", "rx", "ry", "dx", "dy", "width", "height",
        "font-size", "stroke-width", "opacity", "fill-opacity", "stroke-opacity", "stroke-miterlimit", "stroke-dashoffset"
    ]
    private static let keywords: [String: Set<String>] = [
        "fill-rule": ["nonzero", "evenodd"], "stroke-linecap": ["butt", "round", "square"],
        "stroke-linejoin": ["arcs", "bevel", "miter", "miter-clip", "round"],
        "text-anchor": ["start", "middle", "end"],
        "dominant-baseline": ["auto", "central", "middle", "hanging", "alphabetic", "text-before-edge", "text-after-edge"],
        "font-style": ["normal", "italic", "oblique"], "font-weight": ["normal", "bold", "lighter", "bolder", "100", "200", "300", "400", "500", "600", "700", "800", "900"]
    ]

    static func jpeg(from data: Data) -> Data? {
        guard data.count <= inputLimit,
              let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              document.dtd == nil, document.children?.contains(where: { $0.kind == .processingInstruction }) != true,
              let source = document.rootElement(), source.localName == "svg" else { return nil }
        var remainingNodes = 2_000
        var remainingNumbers = 32_000
        guard let drawing = copy(source, depth: 0, nodes: &remainingNodes, numbers: &remainingNumbers) else { return nil }
        let viewBox = drawing.attribute(forName: "viewBox")?.stringValue?
            .split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Double($0) }
        if let viewBox, viewBox.count != 4 || viewBox[2] <= 0 || viewBox[3] <= 0 { return nil }
        func dimension(_ name: String) -> Double? {
            guard let value = drawing.attribute(forName: name)?.stringValue else { return nil }
            return Double(value.hasSuffix("px") ? String(value.dropLast(2)) : value)
        }
        let width = dimension("width") ?? viewBox?[2] ?? 300
        let height = dimension("height") ?? viewBox?[3] ?? 150
        guard width > 0, height > 0 else { return nil }
        let longest = max(width, height)
        let pixelWidth = max(1, Int((width / longest * 1_024).rounded()))
        let pixelHeight = max(1, Int((height / longest * 1_024).rounded()))
        drawing.removeAttribute(forName: "width")
        drawing.removeAttribute(forName: "height")
        drawing.addAttribute(XMLNode.attribute(withName: "width", stringValue: String(pixelWidth)) as! XMLNode)
        drawing.addAttribute(XMLNode.attribute(withName: "height", stringValue: String(pixelHeight)) as! XMLNode)
        if viewBox == nil { drawing.addAttribute(XMLNode.attribute(withName: "viewBox", stringValue: "0 0 \(width) \(height)") as! XMLNode) }
        drawing.addNamespace(XMLNode.namespace(withName: "", stringValue: "http://www.w3.org/2000/svg") as! XMLNode)

        let bounds = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        var proposed = bounds
        guard let vector = NSImage(data: XMLDocument(rootElement: drawing).xmlData),
              let image = vector.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.draw(image, in: bounds)
        return context.makeImage().flatMap(CoverImage.jpeg(from:))
    }

    private static func copy(_ source: XMLElement, depth: Int, nodes: inout Int, numbers: inout Int) -> XMLElement? {
        guard nodes > 0, depth <= 32, let name = source.localName, elements.contains(name),
              depth == 0 || name != "svg", source.uri == nil || source.uri == "http://www.w3.org/2000/svg" else { return nil }
        nodes -= 1
        let result = XMLElement(name: name)
        var attributes: [String: String] = [:]
        for attribute in source.attributes ?? [] {
            guard let key = attribute.name, let value = attribute.stringValue else { return nil }
            if ["id", "class", "version", "role", "xml:space"].contains(key) || key.hasPrefix("aria-") || key.hasPrefix("data-") { continue }
            guard allowed(value, for: key, numbers: &numbers) else { return nil }
            attributes[key] = value
        }
        result.setAttributesWith(attributes)
        for child in source.children ?? [] {
            switch child.kind {
            case .element:
                guard let element = child as? XMLElement, let safe = copy(element, depth: depth + 1, nodes: &nodes, numbers: &numbers) else { return nil }
                result.addChild(safe)
            case .text:
                if ["text", "tspan", "title", "desc"].contains(name), let value = child.stringValue {
                    let text = XMLNode(kind: .text)
                    text.stringValue = value
                    result.addChild(text)
                }
            case .comment: break
            default: return nil
            }
        }
        return result
    }

    private static func allowed(_ value: String, for key: String, numbers: inout Int) -> Bool {
        guard value.utf8.count <= 96 * 1_024 else { return false }
        if let choices = keywords[key] { return choices.contains(value) }
        switch key {
        case "fill", "stroke", "color":
            return value.wholeMatch(of: /(?:[A-Za-z]{1,24}|#[0-9a-fA-F]{3,8}|rgba?\([0-9.% ,]+\))/) != nil
        case "font-family":
            return value.wholeMatch(of: /[A-Za-z0-9 ,_-]{1,80}/) != nil
        case "preserveAspectRatio":
            return value.wholeMatch(of: /(?:none|x(?:Min|Mid|Max)Y(?:Min|Mid|Max)(?:\s+(?:meet|slice))?)/) != nil
        case "d":
            guard value.wholeMatch(of: /[MmLlHhVvCcSsQqTtAaZzEe0-9.,+\-\s]+/) != nil else { return false }
        case "viewBox", "points", "stroke-dasharray":
            guard value.wholeMatch(of: /[0-9Ee.,+\-\s]+/) != nil else { return false }
        case "transform":
            guard value.wholeMatch(of: /\s*(?:(?:matrix|translate|scale|rotate|skewX|skewY)\([0-9Ee.,+\-\s]+\)[\s,]*)+/) != nil else { return false }
        default:
            guard lengths.contains(key), value.wholeMatch(of: /[-+]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[Ee][-+]?[0-9]+)?(?:px|pt|%)?/) != nil else { return false }
        }
        for number in value.matches(of: /[-+]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[Ee][-+]?[0-9]+)?/) {
            guard numbers > 0, let value = Double(number.0), value.isFinite, abs(value) <= 1_000_000 else { return false }
            numbers -= 1
        }
        return true
    }
}
