// Builds the iOS app icon (1024x1024, opaque, white background + centred logo)
// from pi-web-android's logo.png, matching its adaptive-icon look.
import AppKit

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: make-icon.swift <logo.png> <out.png>\n".data(using: .utf8)!)
    exit(2)
}
let srcPath = args[1], dstPath = args[2]
guard let logo = NSImage(contentsOfFile: srcPath) else {
    FileHandle.standardError.write("cannot read \(srcPath)\n".data(using: .utf8)!)
    exit(1)
}
let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
    FileHandle.standardError.write("cannot create bitmap\n".data(using: .utf8)!)
    exit(1)
}
NSGraphicsContext.saveGraphicsState()
guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    FileHandle.standardError.write("cannot create graphics context\n".data(using: .utf8)!)
    exit(1)
}
NSGraphicsContext.current = ctx
ctx.imageInterpolation = .high
NSColor.white.setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()
let w = CGFloat(size) * 0.66
let rect = NSRect(x: (CGFloat(size) - w) / 2, y: (CGFloat(size) - w) / 2, width: w, height: w)
logo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
NSGraphicsContext.restoreGraphicsState()
guard let data = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("cannot encode png\n".data(using: .utf8)!)
    exit(1)
}
do {
    try data.write(to: URL(fileURLWithPath: dstPath))
} catch {
    FileHandle.standardError.write("cannot write \(dstPath): \(error)\n".data(using: .utf8)!)
    exit(1)
}
