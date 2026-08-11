import AppKit

// Renders the menu using the real RowFormatter.
//   ./render out.png          -> live data (private, for your own checking)
//   ./render out.png --demo   -> synthetic data, safe to publish
let out = CommandLine.arguments[1]
let demo = CommandLine.arguments.contains("--demo")

func fake(_ name: String, _ cmd: String, _ ports: [Int], _ ageHours: Double,
          _ http: Bool, cpu: Double = 0.3, mem: Int = 120_000,
          service: Bool = false) -> Entry {
    var e = Entry(pid: 0, command: cmd, commandLine: cmd, ports: ports,
                  boundLocalOnly: false, cwd: "/Users/dev/code/\(name)",
                  projectRoot: "/Users/dev/code/\(name)",
                  started: Date().addingTimeInterval(-ageHours * 3600),
                  firstSeen: Date().addingTimeInterval(-ageHours * 3600),
                  isProject: !service)
    e.isService = service
    e.cpuPercent = cpu
    e.memoryKB = mem
    if http { e.httpPorts = Set(ports.prefix(1)) } else { e.knownNonHTTP = Set(ports) }
    return e
}

let projects: [Entry]
let services: [Entry]
if demo {
    projects = [
        fake("storefront",    "node",       [3000],             4.2,   true,  cpu: 1.4,  mem: 214_000),
        fake("admin-console", "node",       [5173],             27.5,  true,  cpu: 0.2,  mem: 168_000),
        fake("billing-api",   "python3.12", [5180],             196.0, true,  cpu: 0.0,  mem: 62_400),
        fake("docs-site",     "node",       [5183],             1.1,   true,  cpu: 31.6, mem: 402_000),
        fake("worker-queue",  "node",       [5190],             73.0,  true,  cpu: 3.8,  mem: 1_340_000),
        fake("mobile-app",    "adb",        [5037, 5353, 5554], 168.0, false, cpu: 0.1,  mem: 18_200),
    ]
    services = [
        fake("postgres", "postgres", [5432], 340.0, false, cpu: 0.4, mem: 96_800,  service: true),
        fake("redis",    "redis",    [6379], 340.0, false, cpu: 0.1, mem: 11_300,  service: true),
    ]
} else {
    let all = Scanner.scan(history: HistoryStore())
    projects = all.filter(\.isProject)
    services = all.filter(\.isService)
}

let W: CGFloat = 580, rowH: CGFloat = 26, pad: CGFloat = 14
var blocks: [(String?, [Entry])] = [("Projects", projects)]
if !services.isEmpty { blocks.append(("Services", services)) }
let rows = projects.count + services.count + blocks.count
let H = CGFloat(rows) * rowH + 92

let img = NSImage(size: NSSize(width: W + 40, height: H + 40)); img.lockFocus()
NSColor(calibratedWhite: 0.09, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: W + 40, height: H + 40).fill()
let panel = NSRect(x: 20, y: 20, width: W, height: H)
NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
NSBezierPath(roundedRect: panel, xRadius: 10, yRadius: 10).fill()
NSColor(calibratedWhite: 0.30, alpha: 1).setStroke()
NSBezierPath(roundedRect: panel, xRadius: 10, yRadius: 10).stroke()

var y = panel.maxY - 30
func line(_ s: NSAttributedString, _ x: CGFloat = pad) {
    s.draw(in: NSRect(x: panel.minX + x, y: y, width: W - x - pad, height: 22))
}
func rule() {
    NSColor(calibratedWhite: 0.28, alpha: 1).setFill()
    NSRect(x: panel.minX + 10, y: y + 12, width: W - 20, height: 1).fill()
}
line(NSAttributedString(
    string: "\(projects.count) projects  \u{00B7}  \(services.count) services",
    attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                 .foregroundColor: NSColor(calibratedWhite: 0.55, alpha: 1)]))
y -= 14; rule(); y -= 16
for (title, list) in blocks {
    if let title { line(RowFormatter.sectionLabel(title)); y -= rowH }
    for e in list { line(RowFormatter.row(for: e)); y -= rowH }
}
y -= 2; rule(); y -= 18
line(RowFormatter.legend())
img.unlockFocus()
try! NSBitmapImageRep(data: img.tiffRepresentation!)!
    .representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out) demo=\(demo)")
