#!/usr/bin/env swift
// Render per-agent brand logos (SVG → template PNG) for the app bundle.
//
// Sources: scripts/assets/agent-logos/<source>.svg — official vendor assets
// or vendored monochrome marks from @lobehub/icons-static-svg. See repository
// history and connector notes for each asset's pinned upstream source. Marks
// belong to their respective owners and are used nominatively.
//
// Output: IslandApp/Resources/AgentLogo-<source>.png (+ @2x)
//   - black shapes on transparent background, rendered from the 24×24
//     viewBox at 40/80 px
//   - consumed by IslandAppLib/Theme/AgentBrand.swift, which marks them
//     `isTemplate` so SwiftUI can tint per context (white on the dark
//     panel, label-color in Settings' adaptive background)
//
// Why PNG and not SVG-at-runtime: NSImage's CoreSVG decoding is private,
// version-dependent behavior; rasterizing once at dev time keeps runtime
// dumb and deterministic. Re-run after adding a new SVG:
//
//   swift scripts/make-agent-logos.swift

import AppKit

let root = URL(fileURLWithPath: #filePath)          // …/scripts/make-agent-logos.swift
    .deletingLastPathComponent()                    // …/scripts
    .deletingLastPathComponent()                    // repo root
let svgDir = root.appendingPathComponent("scripts/assets/agent-logos")
let outDir = root.appendingPathComponent("IslandApp/Resources")

/// Normalize an upstream SVG for deterministic CoreSVG template rendering.
///
/// Most marks already use `currentColor`. OpenCode's official square mark is
/// intentionally two-tone, so its reviewed geometry stays byte-for-byte in
/// `scripts/assets` while the rendered template maps the secondary fill to a
/// lower alpha. AppKit can then tint both layers for light/dark contexts
/// without collapsing the mark into an opaque block.
func normalize(_ svg: String, source: String) -> String {
    var normalized = svg
        .replacingOccurrences(of: "height=\"1em\"", with: "height=\"24\"")
        .replacingOccurrences(of: "width=\"1em\"", with: "width=\"24\"")
        .replacingOccurrences(of: "currentColor", with: "#000000")

    normalized = expandingArcFlags(in: normalized)

    if source == "opencode" {
        normalized = normalized
            .replacingOccurrences(
                of: "fill=\"#4B4646\"",
                with: "fill=\"#000000\" fill-opacity=\"0.38\""
            )
            .replacingOccurrences(of: "fill=\"#F1ECEC\"", with: "fill=\"#000000\"")
    }
    return normalized
}

/// CoreSVG misreads arc flags written without separators: in
/// `a6.105 6.105 0 013.046-.415` the flags are `0` and `1` and x is `3.046`,
/// but CoreSVG reads a different argument split and draws the mark shifted and
/// clipped (Codex rendered ~10% high and cut off at the top-left). Every path
/// is re-serialized with explicit separators; the geometry is unchanged.
func expandingArcFlags(in svg: String) -> String {
    let attribute = try! NSRegularExpression(pattern: #"\bd="([^"]*)""#)
    var result = svg
    for match in attribute.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).reversed() {
        guard let range = Range(match.range(at: 1), in: svg) else { continue }
        result.replaceSubrange(range, with: separatedPathData(String(svg[range])))
    }
    return result
}

func separatedPathData(_ data: String) -> String {
    let chars = Array(data)
    var index = 0
    var command: Character = " "
    var argument = 0
    var tokens: [String] = []

    func isSeparator(_ c: Character) -> Bool { c == " " || c == "," || c == "\n" || c == "\t" || c == "\r" }
    func readNumber() -> String {
        var number = ""
        if index < chars.count, chars[index] == "+" || chars[index] == "-" { number.append(chars[index]); index += 1 }
        var seenDot = false
        while index < chars.count {
            let c = chars[index]
            if c.isNumber { number.append(c) }
            else if c == ".", !seenDot { seenDot = true; number.append(c) }
            else { break }
            index += 1
        }
        if index < chars.count, chars[index] == "e" || chars[index] == "E" {
            number.append(chars[index]); index += 1
            if index < chars.count, chars[index] == "+" || chars[index] == "-" { number.append(chars[index]); index += 1 }
            while index < chars.count, chars[index].isNumber { number.append(chars[index]); index += 1 }
        }
        guard !number.isEmpty else { fatalError("unparseable path data near offset \(index): \(data)") }
        return number
    }

    while index < chars.count {
        if isSeparator(chars[index]) { index += 1; continue }
        let c = chars[index]
        if c.isLetter {
            command = c
            argument = 0
            tokens.append(String(c))
            index += 1
            continue
        }
        let isArc = command == "a" || command == "A"
        if isArc, argument % 7 == 3 || argument % 7 == 4 {
            tokens.append(String(c))
            index += 1
        } else {
            tokens.append(readNumber())
        }
        argument += 1
    }
    return tokens.joined(separator: " ")
}

func render(_ image: NSImage, px: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fatalError("bitmap rep alloc failed") }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px),
               from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("png encode failed")
    }
    try png.write(to: url)
}

let fm = FileManager.default
let svgs = try fm.contentsOfDirectory(at: svgDir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "svg" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }

guard !svgs.isEmpty else { fatalError("no SVGs in \(svgDir.path)") }

for svgURL in svgs {
    let source = svgURL.deletingPathExtension().lastPathComponent  // e.g. claude-code
    let svg = normalize(
        try String(contentsOf: svgURL, encoding: .utf8),
        source: source
    )
    guard let image = NSImage(data: Data(svg.utf8)) else {
        fatalError("CoreSVG could not decode \(svgURL.lastPathComponent)")
    }
    let base = outDir.appendingPathComponent("AgentLogo-\(source).png")
    let retina = outDir.appendingPathComponent("AgentLogo-\(source)@2x.png")
    try render(image, px: 40, to: base)
    try render(image, px: 80, to: retina)
    print("rendered AgentLogo-\(source).png (+@2x)")
}
