#!/usr/bin/env swift
// Fits the full-bleed app icon artwork onto Apple's macOS icon grid: the
// artwork is scaled into the 824 pt body on a 1024 canvas and masked by the
// continuous-corner squircle, so the system treats it as a full-shape icon.
//
//   swift scripts/fit-app-icon.swift scripts/assets/app-icon/source.jpg /tmp/AppIcon.png
//   scripts/make-icon.sh /tmp/AppIcon.png

import AppKit
import SwiftUI

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: fit-app-icon.swift <artwork> <output.png>\n".utf8))
    exit(64)
}
guard let artwork = NSImage(contentsOfFile: arguments[1]) else {
    FileHandle.standardError.write(Data("error: cannot read \(arguments[1])\n".utf8))
    exit(1)
}
var proposed = CGRect(origin: .zero, size: artwork.size)
guard let source = artwork.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
      let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
context.interpolationQuality = .high
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
context.addPath(RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: body).cgPath)
context.clip()
// A slight overscan keeps the artwork's own anti-aliased rim outside the mask.
context.draw(source, in: body.insetBy(dx: -6, dy: -6))
guard let image = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: arguments[2]))
print("Wrote \(arguments[2])")
