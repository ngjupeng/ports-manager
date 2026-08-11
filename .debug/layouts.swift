import AppKit

let history = HistoryStore()
let all = Scanner.scan(history: history).filter { $0.isProject || $0.isService }
let entries = Array(all.prefix(6))

let W: CGFloat = 500
func f(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { NSFont.systemFont(ofSize: s, weight: w) }
func mono(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { NSFont.monospacedDigitSystemFont(ofSize: s, weight: w) }

func tinted(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) else { return nil }
    let t = NSImage(size: img.size); t.lockFocus()
    color.set(); NSRect(origin: .zero, size: img.size).fill(using: .sourceOver)
    img.draw(at: .zero, from: .zero, operation: .destinationIn, fraction: 1)
    t.unlockFocus(); return t
}
func glyph(_ name: String) -> NSAttributedString {
    guard let img = tinted(name, 10, .tertiaryLabelColor) else { return NSAttributedString(string: "") }
    let a = NSTextAttachment(); a.image = img
    a.bounds = NSRect(x: 0, y: -1.5, width: img.size.width, height: img.size.height)
    return NSAttributedString(attachment: a)
}
func dot(_ filled: Bool) -> NSAttributedString {
    NSAttributedString(string: filled ? "\u{25CF}" : "\u{25CB}", attributes: [
        .font: f(9), .foregroundColor: filled ? NSColor.systemGreen : NSColor.tertiaryLabelColor])
}
func para(_ stops: [(NSTextAlignment, CGFloat)]) -> NSMutableParagraphStyle {
    let p = NSMutableParagraphStyle()
    p.tabStops = stops.map { NSTextTab(textAlignment: $0.0, location: $0.1) }
    p.lineBreakMode = .byTruncatingTail; return p
}
func styled(_ s: NSMutableAttributedString, _ p: NSParagraphStyle) -> NSAttributedString {
    s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length)); return s
}
func shortDate(_ d: Date) -> String {
    let fm = DateFormatter(); fm.locale = Locale(identifier: "en_US_POSIX"); fm.dateFormat = "MMM d"
    return fm.string(from: d)
}

// A: single line, aligned columns  (currently shipped)
func rowA(_ e: Entry) -> NSAttributedString {
    let extra = e.ports.count - 1
    let s = NSMutableAttributedString()
    s.append(dot(e.servesHTTP))
    s.append(NSAttributedString(string: "\t" + e.displayName, attributes: [.font: f(13), .foregroundColor: NSColor.labelColor]))
    s.append(NSAttributedString(string: "\t" + (extra > 0 ? "\(e.headlinePort) +\(extra)" : "\(e.headlinePort)"), attributes: [.font: mono(12, .medium), .foregroundColor: NSColor.secondaryLabelColor]))
    s.append(NSAttributedString(string: "\t" + e.uptimeShort, attributes: [.font: mono(11), .foregroundColor: NSColor.tertiaryLabelColor]))
    return styled(s, para([(.left, 18), (.right, 300), (.right, 400)]))
}
// B: two lines, aligned columns
func rowB1(_ e: Entry) -> NSAttributedString {
    let s = NSMutableAttributedString()
    s.append(NSAttributedString(string: e.displayName, attributes: [.font: f(13), .foregroundColor: NSColor.labelColor]))
    s.append(NSAttributedString(string: "\t" + "\(e.headlinePort)", attributes: [.font: mono(12, .medium), .foregroundColor: NSColor.secondaryLabelColor]))
    return styled(s, para([(.right, 400)]))
}
func rowB2(_ e: Entry) -> NSAttributedString {
    let s = NSMutableAttributedString()
    s.append(NSAttributedString(string: e.command, attributes: [.font: f(10.5), .foregroundColor: NSColor.tertiaryLabelColor]))
    s.append(NSAttributedString(string: "\tup " + e.uptimeShort, attributes: [.font: mono(10.5), .foregroundColor: NSColor.tertiaryLabelColor]))
    s.append(NSAttributedString(string: "\t" + (e.firstSeen.map(shortDate) ?? "-"), attributes: [.font: f(10.5), .foregroundColor: NSColor.tertiaryLabelColor]))
    return styled(s, para([(.left, 120), (.left, 230)]))
}
// C: two lines, SF Symbol glyphs
func rowC2(_ e: Entry) -> NSAttributedString {
    let grey: [NSAttributedString.Key: Any] = [.font: f(10.5), .foregroundColor: NSColor.tertiaryLabelColor]
    let s = NSMutableAttributedString()
    s.append(glyph("clock")); s.append(NSAttributedString(string: " " + e.uptimeShort + "   ", attributes: grey))
    s.append(glyph(e.servesHTTP ? "globe" : "globe.badge.chevron.backward"))
    s.append(NSAttributedString(string: e.servesHTTP ? " web UI   " : " no web UI   ", attributes: grey))
    s.append(glyph("calendar")); s.append(NSAttributedString(string: " " + (e.firstSeen.map(shortDate) ?? "-"), attributes: grey))
    return s
}

let panels = ["A  single line, aligned columns  (shipped)",
              "B  two lines, aligned columns",
              "C  two lines, SF Symbol glyphs",
              "D  single line, port badge right"]
var heights: [CGFloat] = [CGFloat(entries.count) * 26 + 40,
                          CGFloat(entries.count) * 38 + 40,
                          CGFloat(entries.count) * 38 + 40,
                          CGFloat(entries.count) * 28 + 40]
let total = heights.reduce(0, +) + 20
let img = NSImage(size: NSSize(width: W, height: total)); img.lockFocus()
NSColor(calibratedWhite: 0.16, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: total).fill()

var y = total - 26
func title(_ t: String) {
    NSAttributedString(string: t, attributes: [.font: f(11, .semibold), .foregroundColor: NSColor.systemTeal]).draw(at: NSPoint(x: 14, y: y))
    y -= 22
}
title(panels[0])
for e in entries { rowA(e).draw(in: NSRect(x: 14, y: y, width: W - 28, height: 22)); y -= 26 }
y -= 14
title(panels[1])
for e in entries { rowB1(e).draw(in: NSRect(x: 14, y: y, width: W - 28, height: 20)); y -= 17
                   rowB2(e).draw(in: NSRect(x: 14, y: y, width: W - 28, height: 18)); y -= 21 }
y -= 14
title(panels[2])
for e in entries { rowB1(e).draw(in: NSRect(x: 14, y: y, width: W - 28, height: 20)); y -= 17
                   rowC2(e).draw(in: NSRect(x: 14, y: y, width: W - 28, height: 18)); y -= 21 }
y -= 14
title(panels[3])
for e in entries {
    NSAttributedString(string: e.displayName, attributes: [.font: f(13), .foregroundColor: NSColor.labelColor]).draw(at: NSPoint(x: 14, y: y))
    let pt = "\(e.headlinePort)"
    let ptAttr: [NSAttributedString.Key: Any] = [.font: mono(11, .medium), .foregroundColor: NSColor.labelColor]
    let w = (pt as NSString).size(withAttributes: ptAttr).width
    let pill = NSRect(x: W - 40 - w - 16, y: y + 1, width: w + 16, height: 17)
    NSColor(calibratedWhite: 0.32, alpha: 1).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 8, yRadius: 8).fill()
    (pt as NSString).draw(at: NSPoint(x: pill.minX + 8, y: y + 2), withAttributes: ptAttr)
    NSAttributedString(string: e.uptimeShort, attributes: [.font: mono(10.5), .foregroundColor: NSColor.tertiaryLabelColor])
        .draw(in: NSRect(x: W - 34, y: y + 2, width: 0, height: 14))
    y -= 28
}
img.unlockFocus()
try! NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("wrote")
