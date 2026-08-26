import SwiftUI

// MARK: - Design tokens

enum Style {
    static let panelWidth: CGFloat = 520
    static let rowHeight: CGFloat = 30
    static let hPad: CGFloat = 14

    // column widths; the name column takes whatever is left
    static let dot: CGFloat = 8
    static let port: CGFloat = 58
    static let cpu: CGFloat = 50
    static let bar: CGFloat = 108
    static let uptime: CGFloat = 58
    static let action: CGFloat = 20

    static let healthy = Color(red: 0.30, green: 0.83, blue: 0.42)
    static let alert = Color(red: 0.90, green: 0.29, blue: 0.31)
    static let service = Color(red: 0.60, green: 0.63, blue: 0.72)
    static let heavy = Color(red: 0.48, green: 0.55, blue: 0.72)
    static let warn = Color(red: 0.98, green: 0.60, blue: 0.24)
    /// Deliberately NOT Color.accentColor. Red, orange and green already carry
    /// meaning in this panel, so a user whose accent is red would see an
    /// alarm-coloured globe on every healthy web server.
    static let web = Color(red: 0.31, green: 0.60, blue: 0.98)

    /// A process above this is "running away" and earns a tinted row.
    static let cpuAlert: Double = 25
    /// Fraction of the heaviest process before the memory bar reads as heavy.
    static let memHeavy: Double = 0.6

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Panel

struct PanelView: View {
    @ObservedObject var model: PortsModel
    @ObservedObject var tunnels: TunnelManager = .shared
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(model: model, onQuit: onQuit)
            Divider().overlay(Color.white.opacity(0.10))

            if model.visibleCount == 0 && tunnels.forwards.isEmpty {
                EmptyStateView()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    RemoteSection(tunnels: tunnels)
                    Section(title: "Projects", entries: model.projects, model: model)
                    Section(title: "Services", entries: model.services, model: model)
                    if model.showAll {
                        Section(title: "Other listeners", entries: model.others, model: model)
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .frame(width: Style.panelWidth)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct Section: View {
    let title: String
    let entries: [Entry]
    @ObservedObject var model: PortsModel

    var body: some View {
        if !entries.isEmpty {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Style.hPad)
                .padding(.top, 12)
                .padding(.bottom, 4)

            ForEach(entries, id: \.pid) { entry in
                RowView(entry: entry, ceiling: model.memoryCeiling, model: model)
            }
        }
    }
}

private struct EmptyStateView: View {
    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 6) {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 20))
                    .foregroundStyle(.tertiary)
                Text("Nothing listening")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("Forward a remote port\u{2026}") { ForwardEditor.shared.open() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            Spacer()
        }
        .padding(.vertical, 28)
    }
}

// MARK: - Row

struct RowView: View {
    let entry: Entry
    let ceiling: Int
    @ObservedObject var model: PortsModel
    @State private var hovering = false

    private var isAlert: Bool { (entry.cpuPercent ?? 0) >= Style.cpuAlert }

    private var dotColor: Color {
        if isAlert { return Style.alert }
        return entry.isService ? Style.service : Style.healthy
    }

    private var memFraction: Double {
        guard let kb = entry.memoryKB, ceiling > 0 else { return 0 }
        return min(Double(kb) / Double(ceiling), 1)
    }

    private var barColor: Color {
        if isAlert { return Style.alert.opacity(0.55) }
        if memFraction >= Style.memHeavy { return Style.heavy }
        return Color.primary.opacity(0.28)
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: Style.dot, height: Style.dot)

            Text(entry.displayName)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                // guarantees a gap before the port, which the mock lacked
                .padding(.trailing, 6)

            HStack(spacing: 3) {
                Spacer(minLength: 0)
                Text(verbatim: String(entry.headlinePort))
                    .font(Style.mono(12, .medium))
                    .foregroundStyle(.primary)
                if entry.ports.count > 1 {
                    Text(verbatim: "+\(entry.ports.count - 1)")
                        .font(Style.mono(9))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: Style.port, alignment: .trailing)

            Text(cpuText)
                .font(Style.mono(11))
                .foregroundStyle(isAlert ? AnyShapeStyle(Style.warn) : AnyShapeStyle(.tertiary))
                .frame(width: Style.cpu, alignment: .trailing)

            MemoryBar(fraction: memFraction, label: entry.memText, color: barColor)
                .frame(width: Style.bar, height: 17)

            Text(entry.uptimeShort)
                .font(Style.mono(11))
                .foregroundStyle(.tertiary)
                .frame(width: Style.uptime, alignment: .trailing)

            ActionIcon(entry: entry)
                .frame(width: Style.action, alignment: .trailing)
        }
        .padding(.horizontal, Style.hPad)
        .frame(height: Style.rowHeight)
        .background(rowBackground)
        .contentShape(Rectangle())
        // Left-click opens the same actions the old submenu had. Right-click
        // only would hide Reveal in Finder and Stop behind an invisible gesture.
        .onTapGesture { RowActions.show(for: entry, model: model) }
        .contextMenu { RowMenu(entry: entry, model: model) }
        .onHover { hovering = $0 }
        .help("Click for actions")
    }

    /// An alert tint that stays visible under the hover highlight.
    @ViewBuilder private var rowBackground: some View {
        ZStack {
            if isAlert { Style.alert.opacity(0.14) }
            if hovering { Color.primary.opacity(0.07) }
        }
    }

    /// Idle CPU reads as a dash. Ten repetitions of "0.0%" bury the one row
    /// that is actually burning a core.
    private var cpuText: String {
        guard let c = entry.cpuPercent, c >= 0.1 else { return "\u{2013}" }
        return c < 10 ? String(format: "%.1f%%", c) : String(format: "%.0f%%", c)
    }
}

// MARK: - Pieces

struct MemoryBar: View {
    let fraction: Double
    let label: String
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(0.09))
                RoundedRectangle(cornerRadius: 4)
                    .fill(color)
                    .frame(width: max(4, geo.size.width * fraction))
                HStack {
                    Spacer(minLength: 0)
                    Text(label)
                        .font(Style.mono(10))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 6)
                }
            }
        }
    }
}

struct ActionIcon: View {
    let entry: Entry
    @State private var hovering = false

    private var servesWeb: Bool { entry.servesHTTP }

    var body: some View {
        Button {
            if servesWeb {
                Actions.openInBrowser(port: entry.headlinePort)
            } else {
                Actions.openTerminal(at: entry.projectRoot ?? entry.cwd)
            }
        } label: {
            Image(systemName: servesWeb ? "globe" : "terminal")
                .font(.system(size: 12))
                .foregroundStyle(servesWeb ? AnyShapeStyle(Style.web)
                                           : AnyShapeStyle(.tertiary))
                .opacity(hovering ? 1 : 0.85)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(servesWeb ? "Open http://localhost:\(entry.headlinePort)"
                        : "Open a terminal in the project directory")
    }
}

private struct RowMenu: View {
    let entry: Entry
    @ObservedObject var model: PortsModel

    var body: some View {
        if entry.servesHTTP {
            ForEach(entry.httpPorts.sorted(), id: \.self) { port in
                Button("Open http://localhost:\(port)") { Actions.openInBrowser(port: port) }
            }
        }
        if let path = entry.projectRoot ?? entry.cwd {
            Button("Reveal in Finder") { Actions.reveal(path) }
            Button("Open in Terminal") { Actions.openTerminal(at: path) }
        }
        Button("Copy PID \(entry.pid)") { Actions.copy("\(entry.pid)") }
        Divider()
        Text(entry.commandLine.prefix(70))
        if entry.ports.count > 1 {
            Text("Ports: " + entry.ports.map(String.init).joined(separator: ", "))
        }
        if let first = entry.firstSeen {
            Text("First run: " + HistoryStore.dateText.string(from: first))
        }
        Divider()
        Button("Stop process") { model.terminate(entry, force: false) }
        Button("Force kill") { model.terminate(entry, force: true) }
    }
}

// MARK: - Header

struct HeaderView: View {
    @ObservedObject var model: PortsModel
    var onQuit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("Ports Manager")
                .font(.system(size: 14, weight: .semibold))
            Spacer()

            Button { ForwardEditor.shared.open() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Forward a port from a remote machine")

            // An AppKit menu rather than a SwiftUI Menu: its appearance is
            // deterministic, and ImageRenderer cannot rasterise the SwiftUI
            // one, which would leave the preview unverifiable.
            Button { showSettingsMenu() } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings")

            Button(action: onQuit) {
                Image(systemName: "power")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Quit Ports Manager")
        }
        .padding(.horizontal, Style.hPad)
        .frame(height: 40)
    }

    private func showSettingsMenu() {
        let menu = NSMenu()

        let all = NSMenuItem(title: "Show all listeners",
                             action: #selector(MenuTarget.toggleShowAll), keyEquivalent: "")
        all.state = model.showAll ? .on : .off
        all.target = MenuTarget.shared
        menu.addItem(all)

        let forward = NSMenuItem(title: "Forward a remote port\u{2026}",
                                 action: #selector(MenuTarget.addForward), keyEquivalent: "")
        forward.target = MenuTarget.shared
        menu.addItem(forward)

        let refresh = NSMenuItem(title: "Refresh now",
                                 action: #selector(MenuTarget.refresh), keyEquivalent: "")
        refresh.target = MenuTarget.shared
        menu.addItem(refresh)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "Launch at login",
                               action: #selector(MenuTarget.toggleLogin), keyEquivalent: "")
        login.state = LoginItem.isEnabled ? .on : .off
        login.target = MenuTarget.shared
        menu.addItem(login)

        MenuTarget.shared.model = model
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

/// Builds the per-row action menu in AppKit, so a left-click on a row shows
/// exactly what the old NSMenu submenu did.
@MainActor
enum RowActions {
    static func show(for entry: Entry, model: PortsModel) {
        let target = RowActionTarget.shared
        target.entry = entry
        target.model = model

        let menu = NSMenu()
        func add(_ title: String, _ selector: Selector, _ tag: Int = 0) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = target
            item.tag = tag
            menu.addItem(item)
        }
        func info(_ text: String) {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        for port in entry.httpPorts.sorted() {
            add("Open http://localhost:\(port)", #selector(RowActionTarget.open(_:)), port)
        }
        if entry.projectRoot ?? entry.cwd != nil {
            add("Reveal in Finder", #selector(RowActionTarget.reveal))
            add("Open in Terminal", #selector(RowActionTarget.terminal))
        }
        add("Copy PID \(entry.pid)", #selector(RowActionTarget.copyPID))

        menu.addItem(.separator())
        info(String(entry.commandLine.prefix(70)))
        if let path = entry.projectRoot ?? entry.cwd {
            info(abbreviate(path))
        }
        if entry.ports.count > 1 {
            info("Ports: " + entry.ports.map(String.init).joined(separator: ", "))
        }
        info("Binding: " + (entry.boundLocalOnly ? "localhost only" : "all interfaces"))
        if let started = entry.started {
            info("Started: " + HistoryStore.dateText.string(from: started))
        }
        if let first = entry.firstSeen {
            info("First run: " + HistoryStore.dateText.string(from: first))
        }

        menu.addItem(.separator())
        add("Stop process", #selector(RowActionTarget.stop))
        add("Force kill", #selector(RowActionTarget.forceKill))

        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

@MainActor
final class RowActionTarget: NSObject {
    static let shared = RowActionTarget()
    var entry: Entry?
    weak var model: PortsModel?

    @objc func open(_ sender: NSMenuItem) { Actions.openInBrowser(port: sender.tag) }
    @objc func reveal() {
        if let p = entry?.projectRoot ?? entry?.cwd { Actions.reveal(p) }
    }
    @objc func terminal() { Actions.openTerminal(at: entry?.projectRoot ?? entry?.cwd) }
    @objc func copyPID() { if let e = entry { Actions.copy("\(e.pid)") } }
    @objc func stop() { if let e = entry { model?.terminate(e, force: false) } }
    @objc func forceKill() { if let e = entry { model?.terminate(e, force: true) } }
}

/// AppKit menus need an ObjC target; SwiftUI structs cannot be one.
@MainActor
final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    weak var model: PortsModel?

    @objc func toggleShowAll() { model?.showAll.toggle() }
    @objc func refresh() { model?.refresh() }
    @objc func addForward() { ForwardEditor.shared.open() }
    @objc func toggleLogin() { LoginItem.set(!LoginItem.isEnabled) }
}
