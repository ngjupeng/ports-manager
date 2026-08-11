import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let history = HistoryStore()
    private var entries: [Entry] = []
    private var refreshTimer: Timer?
    private var scanning = false

    private var showAll: Bool {
        get { UserDefaults.standard.bool(forKey: "showAllListeners") }
        set { UserDefaults.standard.set(newValue, forKey: "showAllListeners") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            // Medium at 16pt: heavier weights thicken the internal shelf lines
            // until the rack reads as a solid block at menu bar size.
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            button.image = NSImage(systemSymbolName: "server.rack",
                                   accessibilityDescription: "Ports Manager")?
                .withSymbolConfiguration(config)
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
        }
        menu.delegate = self
        statusItem.menu = menu

        refresh()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    // MARK: - scanning

    private func refresh(then completion: (() -> Void)? = nil) {
        guard !scanning else { completion?(); return }
        scanning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let scanned = Scanner.scan(history: self.history)
            DispatchQueue.main.async {
                self.entries = scanned
                self.scanning = false
                self.updateStatusTitle()
                completion?()
            }
        }
    }

    private var visibleEntries: [Entry] {
        showAll ? entries : entries.filter { $0.isProject || $0.isService }
    }

    private func updateStatusTitle() {
        let count = visibleEntries.count
        statusItem.button?.title = count > 0 ? " \(count)" : ""
    }

    // MARK: - menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Rebuild from the last scan immediately so the menu never blocks,
        // then kick a fresh scan for the next open.
        rebuild(menu)
        refresh()
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        let list = visibleEntries
        let projects = list.filter(\.isProject)
        let services = list.filter(\.isService)
        let others = list.filter { !$0.isProject && !$0.isService }

        var summary: [String] = []
        if !projects.isEmpty { summary.append("\(projects.count) project\(projects.count == 1 ? "" : "s")") }
        if !services.isEmpty { summary.append("\(services.count) service\(services.count == 1 ? "" : "s")") }
        if !others.isEmpty { summary.append("\(others.count) other") }

        let header = NSMenuItem()
        header.attributedTitle = attributed(
            title: list.isEmpty ? "Nothing listening" : summary.joined(separator: " · "),
            subtitle: showAll ? "all listeners" : "projects and services"
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        addSection(to: menu, title: nil, entries: projects)
        addSection(to: menu, title: "Services", entries: services)
        addSection(to: menu, title: "Other listeners", entries: others)

        if !list.isEmpty {
            menu.addItem(.separator())
            let legend = NSMenuItem()
            legend.attributedTitle = RowFormatter.legend()
            legend.isEnabled = false
            menu.addItem(legend)
            menu.addItem(.separator())
        }

        let toggle = NSMenuItem(title: "Show all listeners",
                                action: #selector(toggleShowAll), keyEquivalent: "")
        toggle.target = self
        toggle.state = showAll ? .on : .off
        menu.addItem(toggle)

        let login = NSMenuItem(title: "Launch at login",
                               action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(login)

        let reload = NSMenuItem(title: "Refresh now", action: #selector(refreshNow), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Ports Manager", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func addSection(to menu: NSMenu, title: String?, entries: [Entry]) {
        guard !entries.isEmpty else { return }
        if let title {
            menu.addItem(.separator())
            let label = NSMenuItem()
            label.attributedTitle = RowFormatter.sectionLabel(title)
            label.isEnabled = false
            menu.addItem(label)
        }
        for entry in entries { menu.addItem(item(for: entry)) }
    }

    private func item(for entry: Entry) -> NSMenuItem {
        let item = NSMenuItem()
        item.attributedTitle = RowFormatter.row(for: entry)
        item.submenu = submenu(for: entry)
        return item
    }

    private func submenu(for entry: Entry) -> NSMenu {
        let sub = NSMenu()

        for port in entry.ports {
            if entry.httpPorts.contains(port) {
                let open = NSMenuItem(title: "Open http://localhost:\(port)",
                                      action: #selector(openPort(_:)), keyEquivalent: "")
                open.target = self
                open.representedObject = port
                sub.addItem(open)
            } else if entry.knownNonHTTP.contains(port) {
                // Listening, but a browser will only ever show "can't connect".
                sub.addItem(info("Port \(port)", "listening, not HTTP"))
            } else {
                let open = NSMenuItem(title: "Try http://localhost:\(port)",
                                      action: #selector(openPort(_:)), keyEquivalent: "")
                open.target = self
                open.representedObject = port
                sub.addItem(open)
            }
        }

        if entry.projectRoot != nil {
            let reveal = NSMenuItem(title: "Reveal project in Finder",
                                    action: #selector(revealProject(_:)), keyEquivalent: "")
            reveal.target = self
            reveal.representedObject = entry.projectRoot
            sub.addItem(reveal)
        }

        let copy = NSMenuItem(title: "Copy PID \(entry.pid)",
                              action: #selector(copyPID(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = entry.pid
        sub.addItem(copy)

        sub.addItem(.separator())
        sub.addItem(info("Command", truncate(entry.commandLine, 60)))
        if let path = entry.projectRoot ?? entry.cwd {
            sub.addItem(info("Path", truncate(abbreviate(path), 60)))
        }
        sub.addItem(info("Binding", entry.boundLocalOnly ? "localhost only" : "all interfaces"))
        if entry.ports.count > 1 {
            sub.addItem(info("All ports", entry.ports.map(String.init).joined(separator: ", ")))
        }
        if let started = entry.started {
            sub.addItem(info("Started", HistoryStore.dateText.string(from: started)))
        }
        if let first = entry.firstSeen {
            sub.addItem(info("First run", HistoryStore.dateText.string(from: first)))
        }

        sub.addItem(.separator())
        let stop = NSMenuItem(title: "Stop process", action: #selector(stopProcess(_:)), keyEquivalent: "")
        stop.target = self
        stop.representedObject = entry.pid
        sub.addItem(stop)

        let force = NSMenuItem(title: "Force kill (SIGKILL)", action: #selector(forceKill(_:)), keyEquivalent: "")
        force.target = self
        force.representedObject = entry.pid
        sub.addItem(force)

        return sub
    }

    private func info(_ label: String, _ value: String) -> NSMenuItem {
        let item = NSMenuItem()
        item.attributedTitle = NSAttributedString(
            string: "\(label): \(value)",
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        item.isEnabled = false
        return item
    }

    private func attributed(title: String, subtitle: String) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 1
        let s = NSMutableAttributedString(
            string: title,
            attributes: [
                .font: NSFont.menuFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: para,
            ])
        s.append(NSAttributedString(
            string: "\n" + subtitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: para,
            ]))
        return s
    }

    // MARK: - actions

    @objc private func toggleShowAll() {
        showAll = !showAll
        updateStatusTitle()
    }

    @objc private func refreshNow() { refresh() }

    @objc private func openPort(_ sender: NSMenuItem) {
        guard let port = sender.representedObject as? Int,
              let url = URL(string: "http://localhost:\(port)") else { return }
        // Global config: use Brave, never Chrome.
        let brave = URL(fileURLWithPath: "/Applications/Brave Browser.app")
        if FileManager.default.fileExists(atPath: brave.path) {
            let cfg = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: brave, configuration: cfg)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func revealProject(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    @objc private func copyPID(_ sender: NSMenuItem) {
        guard let pid = sender.representedObject as? Int32 else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(pid), forType: .string)
    }

    @objc private func stopProcess(_ sender: NSMenuItem) { performTerminate(sender, force: false) }
    @objc private func forceKill(_ sender: NSMenuItem) { performTerminate(sender, force: true) }

    private func performTerminate(_ sender: NSMenuItem, force: Bool) {
        guard let pid = sender.representedObject as? Int32 else { return }
        let name = entries.first { $0.pid == pid }?.displayName ?? "process \(pid)"
        Scanner.terminate(pid, force: force) { [weak self] ok in
            guard let self else { return }
            self.refresh()
            if !ok { self.notifyFailure(name: name, pid: pid) }
        }
    }

    private func notifyFailure(name: String, pid: Int32) {
        let alert = NSAlert()
        alert.messageText = "Could not stop \(name)"
        alert.informativeText = "PID \(pid) is still running. It may be owned by another user or supervised by a process manager that restarts it."
        alert.alertStyle = .warning
        alert.runModal()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change login item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - formatting helpers

    private func truncate(_ s: String, _ max: Int) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)) + "…"
    }

    private func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? "MMM d" : "MMM d yyyy"
        return f.string(from: date)
    }
}
