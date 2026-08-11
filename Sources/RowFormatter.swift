import AppKit

/// Builds the attributed strings used for menu rows.
///
/// Lives apart from AppDelegate so the offscreen renderer in `.debug` can draw
/// the exact same output and verify column alignment without a screenshot.
enum RowFormatter {

    /// Column positions in points. Tab stops make every row line up down the
    /// whole menu, which is what removes the need for separators.
    enum Column {
        static let name: CGFloat = 18
        static let port: CGFloat = 236
        static let cpu: CGFloat = 296
        static let memory: CGFloat = 372
        static let uptime: CGFloat = 446
    }

    static func paragraphStyle() -> NSMutableParagraphStyle {
        let para = NSMutableParagraphStyle()
        para.tabStops = [
            NSTextTab(textAlignment: .left,  location: Column.name),
            NSTextTab(textAlignment: .right, location: Column.port),
            NSTextTab(textAlignment: .right, location: Column.cpu),
            NSTextTab(textAlignment: .right, location: Column.memory),
            NSTextTab(textAlignment: .right, location: Column.uptime),
        ]
        para.lineBreakMode = .byTruncatingTail
        return para
    }

    /// One line: status dot, name, port, uptime.
    static func row(for entry: Entry) -> NSAttributedString {
        let extra = entry.ports.count - 1
        let portText = extra > 0
            ? "\(entry.headlinePort) +\(extra)"
            : "\(entry.headlinePort)"

        let row = NSMutableAttributedString()
        row.append(dot(filled: entry.servesHTTP))
        row.append(NSAttributedString(
            string: "\t" + truncate(entry.displayName, 30),
            attributes: [
                .font: NSFont.menuFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor,
            ]))
        row.append(NSAttributedString(
            string: "\t" + portText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))

        let metric: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        // A process burning real CPU is the thing you most want to notice.
        var cpuAttr = metric
        if let c = entry.cpuPercent, c >= 25 {
            cpuAttr[.foregroundColor] = NSColor.systemOrange
        }
        row.append(NSAttributedString(string: "\t" + entry.cpuText, attributes: cpuAttr))
        row.append(NSAttributedString(string: "\t" + entry.memText, attributes: metric))
        row.append(NSAttributedString(string: "\t" + entry.uptimeShort, attributes: metric))
        row.addAttribute(.paragraphStyle, value: paragraphStyle(),
                         range: NSRange(location: 0, length: row.length))
        return row
    }

    static func dot(filled: Bool) -> NSAttributedString {
        NSAttributedString(
            string: filled ? "\u{25CF}" : "\u{25CB}",
            attributes: [
                .font: NSFont.systemFont(ofSize: 9),
                .foregroundColor: filled ? NSColor.systemGreen : NSColor.tertiaryLabelColor,
            ])
    }

    static func legend() -> NSAttributedString {
        let grey: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        let key = NSMutableAttributedString()
        key.append(dot(filled: true))
        key.append(NSAttributedString(string: " serves HTTP    ", attributes: grey))
        key.append(dot(filled: false))
        key.append(NSAttributedString(string: " no web UI", attributes: grey))
        return key
    }

    static func sectionLabel(_ title: String) -> NSAttributedString {
        NSAttributedString(
            string: title.uppercased(),
            attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ])
    }

    static func truncate(_ s: String, _ max: Int) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)) + "\u{2026}"
    }

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
