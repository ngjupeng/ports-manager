import AppKit

let candidates = [
    "point.3.filled.connected.trianglepath.dotted",
    "point.3.connected.trianglepath.dotted",
    "server.rack",
    "network",
    "powerplug.fill",
    "cable.connector",
    "antenna.radiowaves.left.and.right",
    "dot.radiowaves.left.and.right",
    "app.connected.to.app.below.fill",
    "externaldrive.connected.to.line.below.fill",
    "bolt.horizontal.circle.fill",
    "gauge.with.dots.needle.33percent",
    "circle.grid.3x3.fill",
    "square.stack.3d.up.fill",
    "list.bullet.rectangle.fill",
    "waveform.path.ecg",
]

let rowH: CGFloat = 34, width: CGFloat = 560
let height = CGFloat(candidates.count) * rowH + 20
let image = NSImage(size: NSSize(width: width, height: height))
image.lockFocus()
NSColor(calibratedWhite: 0.18, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

var y = height - rowH
for name in candidates {
    let cfg = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)
    if let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) {
        sym.isTemplate = true
        let tinted = NSImage(size: sym.size)
        tinted.lockFocus()
        NSColor.white.set()
        NSRect(origin: .zero, size: sym.size).fill(using: .sourceOver)
        sym.draw(at: .zero, from: .zero, operation: .destinationIn, fraction: 1)
        tinted.unlockFocus()
        tinted.draw(at: NSPoint(x: 24, y: y + 6), from: .zero, operation: .sourceOver, fraction: 1)
        // the count badge, as it appears in the real menu bar
        NSAttributedString(string: " 8", attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.white,
        ]).draw(at: NSPoint(x: 24 + sym.size.width + 2, y: y + 5))
    } else {
        NSAttributedString(string: "(unavailable)", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.systemRed,
        ]).draw(at: NSPoint(x: 24, y: y + 8))
    }
    NSAttributedString(string: name, attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor(calibratedWhite: 0.65, alpha: 1),
    ]).draw(at: NSPoint(x: 110, y: y + 9))
    y -= rowH
}
image.unlockFocus()
let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("wrote \(CommandLine.arguments[1])")
