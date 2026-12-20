#!/usr/bin/env swift
// Fits the approved transparent logo onto the macOS icon grid.
// Preserve the artwork's own corners and alpha; never apply another mask.
//
//   swift scripts/fit-app-icon.swift scripts/assets/brand/dev-island-logo.png /tmp/AppIcon.png
//   scripts/make-icon.sh /tmp/AppIcon.png

import AppKit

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
let scale = min(body.width / CGFloat(source.width), body.height / CGFloat(source.height))
let size = CGSize(width: CGFloat(source.width) * scale, height: CGFloat(source.height) * scale)
let destination = CGRect(x: body.midX - size.width / 2, y: body.midY - size.height / 2,
                         width: size.width, height: size.height)
context.draw(source, in: destination)
guard let image = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: arguments[2]))
print("Wrote \(arguments[2])")
