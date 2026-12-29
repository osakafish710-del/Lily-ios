// Draws Hibiki's alternate app icon at build time: white "hibiki" in Audiowide
// on a vertical purple gradient, 1024x1024, as the old Hibiki icon had it.
// The push route carries no binaries, so the PNGs are generated on the CI Mac.
//
//   swift scripts/hibiki-icon.swift <Audiowide-Regular.ttf> <Hibiki.appiconset dir>
import AppKit
import CoreText
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: hibiki-icon.swift <font.ttf> <appiconset dir>\n".utf8))
    exit(2)
}
let fontURL = URL(fileURLWithPath: arguments[1])
let outDir = URL(fileURLWithPath: arguments[2], isDirectory: true)

var registerError: Unmanaged<CFError>?
guard CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &registerError) else {
    FileHandle.standardError.write(Data("could not register \(fontURL.path)\n".utf8))
    exit(1)
}
let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor]
guard let name = descriptors?.first.flatMap({ CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }) else {
    FileHandle.standardError.write(Data("no face name in \(fontURL.path)\n".utf8))
    exit(1)
}

let size = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
) else { exit(1) }
rep.size = NSSize(width: size, height: size)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let rect = NSRect(x: 0, y: 0, width: size, height: size)
let top = NSColor(red: 120 / 255, green: 80 / 255, blue: 220 / 255, alpha: 1)
let bottom = NSColor(red: 60 / 255, green: 40 / 255, blue: 150 / 255, alpha: 1)
NSGradient(starting: top, ending: bottom)?.draw(in: rect, angle: -90)

// Fit the word to the old icon's width by binary-searching the point size.
let word = "hibiki" as NSString
func width(at pointSize: CGFloat) -> CGFloat {
    let font = NSFont(name: name, size: pointSize) ?? .systemFont(ofSize: pointSize)
    return word.size(withAttributes: [.font: font]).width
}
var low: CGFloat = 10
var high: CGFloat = 1000
while high - low > 0.5 {
    let mid = (low + high) / 2
    if width(at: mid) <= 600 { low = mid } else { high = mid }
}
let font = NSFont(name: name, size: low) ?? .systemFont(ofSize: low)
let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
let wordSize = word.size(withAttributes: attributes)
word.draw(
    at: NSPoint(x: (CGFloat(size) - wordSize.width) / 2, y: (CGFloat(size) - wordSize.height) / 2),
    withAttributes: attributes
)
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
for file in ["default.png", "dark.png", "tinted.png"] {
    try png.write(to: outDir.appendingPathComponent(file))
}
print("hibiki icon: \(png.count) bytes in \(outDir.path)")
