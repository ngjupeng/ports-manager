import SwiftUI

// MARK: - Section

struct RemoteSection: View {
    @ObservedObject var tunnels: TunnelManager

    var body: some View {
        if !tunnels.forwards.isEmpty {
            Text("REMOTE")
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Style.hPad)
                .padding(.top, 12)
                .padding(.bottom, 4)

            ForEach(tunnels.forwards) { forward in
                TunnelRowView(forward: forward, tunnels: tunnels)
            }
        }
    }
}

// MARK: - Row

struct TunnelRowView: View {
    let forward: Forward
    @ObservedObject var tunnels: TunnelManager
    @State private var hovering = false

    private var state: TunnelState { tunnels.state(forward) }

    private var dotColor: Color {
        switch state {
        case .connected: return Style.healthy
        case .connecting: return Style.warn
        case .retrying: return Style.warn
        case .failed: return Style.alert
        case .off: return Color.primary.opacity(0.25)
        }
    }

    private var statusColor: Color {
        switch state {
        case .failed: return Style.alert
        case .retrying, .connecting: return Style.warn
        default: return Color.secondary
        }
    }

    private var uptime: String {
        guard let since = tunnels.connectedSince[forward.id] else { return "\u{2013}" }
        return Uptime.short(since: since)
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: Style.dot, height: Style.dot)

            HStack(spacing: 6) {
                Text(forward.host)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !forward.displayLabel.isEmpty {
                    Text(forward.displayLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 6)

            Text(forward.routeText)
                .font(Style.mono(12, .medium))
                .foregroundStyle(state.isLive ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: Style.port + Style.cpu + 10, alignment: .trailing)

            Text(state.text)
                .font(Style.mono(11))
                .foregroundStyle(statusColor)
                .lineLimit(1)
                .frame(width: Style.bar, alignment: .trailing)

            Text(uptime)
                .font(Style.mono(11))
                .foregroundStyle(.tertiary)
                .frame(width: Style.uptime, alignment: .trailing)

            TunnelActionIcon(forward: forward, tunnels: tunnels)
                .frame(width: Style.action, alignment: .trailing)
        }
        .padding(.horizontal, Style.hPad)
        .frame(height: Style.rowHeight)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onTapGesture { TunnelRowActions.show(for: forward, tunnels: tunnels) }
        .onHover { hovering = $0 }
        .help(helpText)
    }

    @ViewBuilder private var rowBackground: some View {
        ZStack {
            if case .failed = state { Style.alert.opacity(0.14) }
            if hovering { Color.primary.opacity(0.07) }
        }
    }

    private var helpText: String {
        if let detail = state.detail { return detail }
        return "\(forward.host):\(forward.remotePort) on \(forward.localURL)"
    }
}

private struct TunnelActionIcon: View {
    let forward: Forward
    @ObservedObject var tunnels: TunnelManager

    var body: some View {
        switch tunnels.state(forward) {
        case .connected where tunnels.servesHTTP.contains(forward.id):
            Button { Actions.openInBrowser(port: forward.localPort) } label: {
                Image(systemName: "globe")
                    .font(.system(size: 12))
                    .foregroundStyle(Style.web)
            }
            .buttonStyle(.plain)
            .help("Open \(forward.localURL)")

        case .connected:
            // Not everything worth forwarding is a web page. A database gets
            // its address copied instead of opened in a browser that cannot
            // speak to it.
            Button { Actions.copy("localhost:\(forward.localPort)") } label: {
                Image(systemName: "link")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Copy localhost:\(forward.localPort)")

        case .connecting, .retrying:
            // A SwiftUI ProgressView rasterises as a "prohibited" glyph in the
            // offscreen renderer, which made the panel unverifiable.
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11))
                .foregroundStyle(Style.warn)

        case .off, .failed:
            Button { tunnels.start(forward) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help("Open the tunnel")
        }
    }
}

enum Uptime {
    static func short(since: Date) -> String {
        let s = Int(Date().timeIntervalSince(since))
        if s < 60 { return "\(s)s" }
        let m = s / 60, h = m / 60, d = h / 24
        if m < 60 { return "\(m)m" }
        if h < 24 { return "\(h)h \(m % 60)m" }
        return "\(d)d \(h % 24)h"
    }
}

// MARK: - Row menu

@MainActor
enum TunnelRowActions {
    static func show(for forward: Forward, tunnels: TunnelManager) {
        let target = TunnelActionTarget.shared
        target.forward = forward
        target.tunnels = tunnels

        let menu = NSMenu()
        func add(_ title: String, _ selector: Selector) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = target
            menu.addItem(item)
        }
        func info(_ text: String) {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        let state = tunnels.state(forward)
        if state.isLive, tunnels.servesHTTP.contains(forward.id) {
            add("Open \(forward.localURL)", #selector(TunnelActionTarget.openBrowser))
        }
        add("Copy \(forward.localURL)", #selector(TunnelActionTarget.copyURL))

        menu.addItem(.separator())
        switch state {
        case .connected, .connecting, .retrying:
            add("Close tunnel", #selector(TunnelActionTarget.stop))
            add("Restart tunnel", #selector(TunnelActionTarget.restart))
        case .off, .failed:
            add("Open tunnel", #selector(TunnelActionTarget.start))
        }

        let auto = NSMenuItem(title: "Open at launch",
                              action: #selector(TunnelActionTarget.toggleAutoStart),
                              keyEquivalent: "")
        auto.target = target
        auto.state = forward.autoStart ? .on : .off
        menu.addItem(auto)

        add("Edit\u{2026}", #selector(TunnelActionTarget.edit))
        add("Remove forward", #selector(TunnelActionTarget.remove))

        menu.addItem(.separator())
        info("ssh \(forward.host)")
        info("remote \(forward.remoteBind):\(forward.remotePort)")
        if let detail = state.detail { info(String(detail.prefix(70))) }

        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

@MainActor
final class TunnelActionTarget: NSObject {
    static let shared = TunnelActionTarget()
    var forward: Forward?
    weak var tunnels: TunnelManager?

    @objc func openBrowser() {
        if let f = forward { Actions.openInBrowser(port: f.localPort) }
    }
    @objc func copyURL() { if let f = forward { Actions.copy(f.localURL) } }
    @objc func start() { if let f = forward { tunnels?.start(f) } }
    @objc func stop() { if let f = forward { tunnels?.stop(f) } }
    @objc func restart() { if let f = forward { tunnels?.restart(f) } }
    @objc func remove() { if let f = forward { tunnels?.remove(f) } }
    @objc func toggleAutoStart() {
        if let f = forward { tunnels?.setAutoStart(f, !f.autoStart) }
    }
    @objc func edit() { if let f = forward { ForwardEditor.shared.open(editing: f) } }
}
