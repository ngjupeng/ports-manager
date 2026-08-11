import SwiftUI
import AppKit

// Renders the real PanelView to a PNG.
//   ./render out.png          live data
//   ./render out.png --demo   synthetic data, safe to publish
let out = CommandLine.arguments[1]
let demo = CommandLine.arguments.contains("--demo")

func fake(_ n: String, _ c: String, _ p: [Int], _ h: Double, _ http: Bool,
          _ cpu: Double, _ mem: Int, _ svc: Bool = false) -> Entry {
    var e = Entry(pid: Int32(abs(n.hashValue % 90000) + 1000), command: c, commandLine: c,
                  ports: p, boundLocalOnly: false,
                  cwd: "/Users/dev/code/\(n)", projectRoot: "/Users/dev/code/\(n)",
                  started: Date().addingTimeInterval(-h * 3600),
                  firstSeen: Date().addingTimeInterval(-h * 3600), isProject: !svc)
    e.isService = svc; e.cpuPercent = cpu; e.memoryKB = mem
    if http { e.httpPorts = Set(p.prefix(1)) } else { e.knownNonHTTP = Set(p) }
    return e
}

MainActor.assumeIsolated {
    let model = PortsModel()
    if demo {
        model.loadForPreview(
            projects: [
                fake("storefront",              "node", [3000], 4.2,  true,  1.4,  214_000),
                fake("inventory-reconciler-api", "py",   [5181], 196,  true,  0.0,  62_400),
                fake("docs-site",               "node", [5183], 1.1,  true,  31.6, 402_000),
                fake("worker-queue",            "node", [5190], 73,   true,  3.8,  1_340_000),
                fake("acme-app/mobile",         "adb",  [5037, 5353, 5554], 168, false, 0.0, 18_200),
            ],
            services: [
                fake("postgres", "postgres", [5432], 340, false, 0.4, 96_800, true),
                fake("redis",    "redis",    [6379], 340, false, 0.0, 11_300, true),
            ])
    } else {
        model.scanSynchronouslyForPreview()
    }

    // Dark is the primary appearance, so render it that way. Both the
    // SwiftUI environment and the AppKit drawing appearance must agree or
    // semantic colours resolve light while the tokens resolve dark.
    let dark = NSAppearance(named: .darkAqua)!
    var png: Data?
    dark.performAsCurrentDrawingAppearance {
        let renderer = ImageRenderer(content:
            PanelView(model: model)
                .environment(\.colorScheme, .dark)
                .padding(20)
                .background(Color(white: 0.05)))
        renderer.scale = 2
        if let img = renderer.nsImage, let tiff = img.tiffRepresentation {
            png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        }
    }
    guard let png else { print("render failed"); exit(1) }
    try! png.write(to: URL(fileURLWithPath: out))
    print("wrote \(out) demo=\(demo)")
}
