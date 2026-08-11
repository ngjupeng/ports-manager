import AppKit
let symbol = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "server.rack"
let weights: [(String, NSFont.Weight)] = [("regular",.regular),("medium",.medium),("semibold",.semibold),("bold",.bold)]
let sizes: [CGFloat] = [14, 15, 16, 17, 18]
let rowH: CGFloat = 44, width: CGFloat = 620
let height = CGFloat(weights.count) * rowH + 36
let img = NSImage(size: NSSize(width: width, height: height)); img.lockFocus()
NSColor(calibratedWhite: 0.18, alpha: 1).setFill(); NSRect(x:0,y:0,width:width,height:height).fill()
NSAttributedString(string: symbol, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.systemTeal]).draw(at: NSPoint(x: 20, y: height - 26))
var y = height - rowH - 20
for (wname, w) in weights {
    var x: CGFloat = 24
    for s in sizes {
        let cfg = NSImage.SymbolConfiguration(pointSize: s, weight: w)
        if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let t = NSImage(size: sym.size); t.lockFocus()
            NSColor.white.set(); NSRect(origin:.zero,size:sym.size).fill(using:.sourceOver)
            sym.draw(at:.zero, from:.zero, operation:.destinationIn, fraction:1); t.unlockFocus()
            t.draw(at: NSPoint(x: x, y: y + 12), from:.zero, operation:.sourceOver, fraction:1)
            NSAttributedString(string:" 8",attributes:[.font:NSFont.systemFont(ofSize:13),.foregroundColor:NSColor.white]).draw(at: NSPoint(x: x+sym.size.width+1, y: y+11))
            NSAttributedString(string:"\(Int(s))pt",attributes:[.font:NSFont.monospacedSystemFont(ofSize:9,weight:.regular),.foregroundColor:NSColor(calibratedWhite:0.5,alpha:1)]).draw(at: NSPoint(x: x, y: y))
            x += sym.size.width + 84
        }
    }
    NSAttributedString(string:wname,attributes:[.font:NSFont.monospacedSystemFont(ofSize:11,weight:.regular),.foregroundColor:NSColor(calibratedWhite:0.68,alpha:1)]).draw(at: NSPoint(x: width - 78, y: y + 14))
    y -= rowH
}
img.unlockFocus()
try! NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("wrote")
