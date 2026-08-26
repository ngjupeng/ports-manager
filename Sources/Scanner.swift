import Foundation

/// One running thing that is holding a port.
struct Entry {
    var pid: Int32
    var command: String          // short name from lsof, e.g. "node"
    var commandLine: String      // full argv from ps, e.g. "next-server (v16.2.12)"
    var ports: [Int]
    var boundLocalOnly: Bool     // true when every socket is 127.0.0.1 / ::1
    var cwd: String?
    var projectRoot: String?     // nearest git root, else nearest manifest dir
    var started: Date?
    var firstSeen: Date?         // from the on-disk history store
    var isProject: Bool          // passed the dev-project heuristic
    var isService: Bool = false  // known infrastructure daemon (db, cache, proxy…)
    var httpPorts: Set<Int> = [] // ports that answered an HTTP probe
    var knownNonHTTP: Set<Int> = [] // ports we know speak another protocol
    var cpuPercent: Double? = nil   // ps %cpu: decaying average over ~1 minute
    var memoryKB: Int? = nil        // ps rss, resident set size in kilobytes
    var toolName: String? = nil     // e.g. "gradle" for ~/.gradle/daemon/9.0.0

    /// Directory names that identify nothing on their own. A repo root called
    /// `web` needs its parent to be distinguishable from every other `web`.
    private static let genericDirNames: Set<String> = [
        "web", "app", "apps", "server", "client", "api", "frontend", "backend",
        "ui", "www", "site", "src", "packages", "service", "services", "core",
        "main", "dist", "build",
    ]

    /// "…/acme-app/web" -> "acme-app/web", "…/standalone" -> "standalone"
    private static func qualify(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        guard genericDirNames.contains(name.lowercased()) else { return name }
        let parent = (path as NSString).deletingLastPathComponent
        let parentName = (parent as NSString).lastPathComponent
        guard !parentName.isEmpty, parent != NSHomeDirectory() else { return name }
        return "\(parentName)/\(name)"
    }

    var displayName: String {
        // A daemon is best identified by its own name, not by whatever
        // directory launchd happened to start it from.
        if isService { return toolName ?? command }
        if let root = projectRoot {
            let rootName = Entry.qualify(root)
            // Show monorepo sub-path: "acme-app/server"
            if let cwd, cwd != root, cwd.hasPrefix(root + "/") {
                let sub = String(cwd.dropFirst(root.count + 1))
                let parts = sub.split(separator: "/")
                if let last = parts.last, parts.count <= 3 {
                    return "\(rootName)/\(last)"
                }
            }
            return rootName
        }
        if let cwd, cwd != "/" { return (cwd as NSString).lastPathComponent }
        return command
    }

    var primaryPort: Int { ports.min() ?? 0 }

    var uptimeText: String {
        guard started != nil else { return "unknown uptime" }
        return "up " + uptimeShort
    }

    /// Column-friendly form with no "up " prefix: "3d 17h", "16h 20m", "1h 8m".
    var uptimeShort: String {
        guard let started else { return "?" }
        let s = Int(Date().timeIntervalSince(started))
        if s < 60 { return "\(s)s" }
        let m = s / 60, h = m / 60, d = h / 24
        if m < 60 { return "\(m)m" }
        if h < 24 { return "\(h)h \(m % 60)m" }
        return "\(d)d \(h % 24)h"
    }

    /// One decimal below 10% so an idle server reads "0.4%" not "0%".
    var cpuText: String {
        guard let c = cpuPercent else { return "\u{2013}" }
        return c < 10 ? String(format: "%.1f%%", c) : String(format: "%.0f%%", c)
    }

    var memText: String {
        guard let kb = memoryKB, kb > 0 else { return "\u{2013}" }
        let mb = Double(kb) / 1024
        return mb < 1024 ? String(format: "%.0f MB", mb)
                         : String(format: "%.1f GB", mb / 1024)
    }

    /// True when at least one port answered an HTTP probe.
    var servesHTTP: Bool { !httpPorts.isEmpty }

    /// The port worth showing first: a web port if there is one, else lowest.
    var headlinePort: Int { httpPorts.sorted().first ?? primaryPort }
}

enum Scanner {

    // Processes that hold ports but are never "a project of mine".
    private static let denyCommands: Set<String> = [
        "rapportd", "sharingd", "controlcenter", "airplayxpchelper", "remoted",
        "launchd", "mdnsresponder", "identityservicesd", "cloudd", "coreaudiod",
        "loginwindow", "spotlight", "netbiosd", "sshd", "screensharingd",
        "discord", "slack", "spotify", "zoom.us", "zoom", "wechat", "telegram",
        "dropbox", "google drive", "onedrive", "steam", "obs",
        "safari", "firefox", "brave browser", "google chrome", "chromium", "arc",
        "raycast", "bettertouchtool", "alfred", "karabiner_console_user_server",
    ]

    // Substrings that mark an editor/electron helper process.
    private static let denySubstrings: [String] = [
        "code helper", "cursor helper", "electron", "helper (renderer)",
        "helper (gpu)", "helper (plugin)", "crashpad", "webkit.networking",
        "com.apple.", "chrome_crashpad",
    ]

    /// Infrastructure daemons. These usually run with `cwd = /` or a data
    /// directory, so the project heuristic rejects them — but they hold ports
    /// you care about, so they get their own section instead of being hidden.
    private static let serviceMarkers: [String] = [
        // databases
        "postgres", "postmaster", "mysqld", "mariadb", "mongod", "redis",
        "memcached", "clickhouse", "influxd", "cockroach", "surreal",
        "elasticsearch", "opensearch", "cassandra", "scylla",
        // queues / coordination
        "rabbitmq", "kafka", "zookeeper", "nats", "temporal", "beam.smp",
        "consul", "etcd", "vault",
        // web servers / proxies / tunnels
        "nginx", "httpd", "apache", "caddy", "traefik", "envoy", "haproxy",
        "cloudflared", "ngrok", "localtunnel", "unbound", "dnsmasq",
        // containers / vms
        "docker", "com.docker", "colima", "podman", "qemu", "lima",
        // local dev infra
        "minio", "localstack", "supabase", "hasura", "mailhog", "mailpit",
        "ollama", "prometheus", "grafana", "jaeger",
        // blockchain nodes (local chains and test validators)
        "anvil", "geth", "reth", "hardhat-node", "solana-test-validator",
        "ganache", "stacks-node", "bitcoind", "ipfs",
    ]

    private static let manifests: [String] = [
        "package.json", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt",
        "Gemfile", "composer.json", "mix.exs", "pom.xml", "build.gradle",
        "build.gradle.kts", "Package.swift", "deno.json", "bun.lockb",
        "foundry.toml", "Anchor.toml", "Scarb.toml", "Clarinet.toml", "Move.toml",
        "docker-compose.yml", "Makefile",
    ]

    /// Full scan: listening sockets -> process metadata -> project attribution.
    static func scan(history: HistoryStore) -> [Entry] {
        var byPid = parseListeners()
        guard !byPid.isEmpty else { return [] }

        let pids = byPid.keys.sorted()
        let psInfo = parsePs(pids: pids)
        let cwds = parseCwds(pids: pids)

        var out: [Entry] = []
        for pid in pids {
            // ssh processes this app started are already shown as REMOTE rows;
            // listing them again as a nameless "ssh" listener is pure noise.
            if TunnelRegistry.contains(pid) { continue }
            guard var e = byPid[pid] else { continue }
            if let ps = psInfo[pid] {
                e.commandLine = ps.commandLine
                e.started = ps.started
                e.cpuPercent = ps.cpuPercent
                e.memoryKB = ps.memoryKB
            }
            e.cwd = cwds[pid]
            e.projectRoot = e.cwd.flatMap { projectRoot(for: $0) }
            e.toolName = e.cwd.flatMap { toolDirectory(for: $0) }
            e.isProject = qualifiesAsProject(e)
            e.isService = !e.isProject && qualifiesAsService(e)
            // Only projects and services earn a history entry. Recording every
            // listener fills the store with browser helpers and sandboxed
            // widgets that no one will ever look up.
            //
            // Key on the working directory when there is no manifest or git
            // root, otherwise loose script directories never get an entry and
            // always report an unknown first run.
            if e.isProject || e.isService, let key = e.projectRoot ?? e.cwd {
                e.firstSeen = history.firstSeen(project: key, started: e.started)
            }
            e.ports.sort()
            out.append(e)
        }
        byPid.removeAll()

        // Only probe things the user will actually be offered a link to.
        let targets = out
            .filter { $0.isProject || $0.isService }
            .flatMap { entry in entry.ports.map { (pid: entry.pid, port: $0) } }
        HTTPProbe.probeAll(targets)

        for i in out.indices {
            for port in out[i].ports {
                if HTTPProbe.knownNonHTTP.contains(port) {
                    out[i].knownNonHTTP.insert(port)
                } else if HTTPProbe.cachedResult(pid: out[i].pid, port: port) == true {
                    out[i].httpPorts.insert(port)
                } else if HTTPProbe.cachedResult(pid: out[i].pid, port: port) == false {
                    out[i].knownNonHTTP.insert(port)
                }
            }
        }

        func rank(_ e: Entry) -> Int { e.isProject ? 0 : (e.isService ? 1 : 2) }
        return out.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.primaryPort != b.primaryPort { return a.primaryPort < b.primaryPort }
            return a.displayName < b.displayName
        }
    }

    // MARK: - lsof: who is listening

    private static func parseListeners() -> [Int32: Entry] {
        let uid = String(getuid())
        let raw = Shell.run("/usr/sbin/lsof",
                            ["-nP", "-iTCP", "-sTCP:LISTEN", "-u", uid, "-F", "pcn"])
        var result: [Int32: Entry] = [:]
        var pid: Int32 = 0
        var command = ""

        for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p":
                pid = Int32(value) ?? 0
                command = ""
            case "c":
                command = value
            case "n":
                guard pid != 0, let port = port(fromSocket: value) else { continue }
                let localOnly = value.hasPrefix("127.0.0.1:") || value.hasPrefix("[::1]:")
                if var existing = result[pid] {
                    if !existing.ports.contains(port) { existing.ports.append(port) }
                    existing.boundLocalOnly = existing.boundLocalOnly && localOnly
                    result[pid] = existing
                } else {
                    result[pid] = Entry(pid: pid, command: command, commandLine: command,
                                        ports: [port], boundLocalOnly: localOnly,
                                        cwd: nil, projectRoot: nil, started: nil,
                                        firstSeen: nil, isProject: false)
                }
            default:
                continue
            }
        }
        return result
    }

    /// "*:5273" / "127.0.0.1:18789" / "[::1]:5373" -> 5273 / 18789 / 5373
    private static func port(fromSocket s: String) -> Int? {
        guard let idx = s.lastIndex(of: ":") else { return nil }
        return Int(s[s.index(after: idx)...])
    }

    // MARK: - ps: start time + full command line

    private struct PSInfo {
        var started: Date?
        var commandLine: String
        var cpuPercent: Double?
        var memoryKB: Int?
    }

    private static let lstartFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return f
    }()

    private static func parsePs(pids: [Int32]) -> [Int32: PSInfo] {
        let list = pids.map(String.init).joined(separator: ",")
        // Field order is fixed so token positions stay stable:
        // pid, %cpu, rss, then 5 lstart tokens, then argv.
        let raw = Shell.run("/bin/ps",
                            ["-o", "pid=,%cpu=,rss=,lstart=,command=", "-p", list])
        var result: [Int32: PSInfo] = [:]

        for line in raw.split(separator: "\n") {
            let tokens = line.split(separator: " ", omittingEmptySubsequences: true)
            // pid + %cpu + rss + 5 lstart tokens (Thu Aug 6 23:51:18 2026) + argv
            guard tokens.count >= 9, let pid = Int32(tokens[0]) else { continue }
            let stamp = tokens[3...7].joined(separator: " ")
            result[pid] = PSInfo(started: lstartFormatter.date(from: stamp),
                                 commandLine: tokens[8...].joined(separator: " "),
                                 cpuPercent: Double(tokens[1]),
                                 memoryKB: Int(tokens[2]))
        }
        return result
    }

    // MARK: - lsof: working directory per process

    private static func parseCwds(pids: [Int32]) -> [Int32: String] {
        let list = pids.map(String.init).joined(separator: ",")
        let raw = Shell.run("/usr/sbin/lsof", ["-a", "-p", list, "-d", "cwd", "-F", "pn"])
        var result: [Int32: String] = [:]
        var pid: Int32 = 0
        for line in raw.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            if tag == "p" { pid = Int32(value) ?? 0 }
            if tag == "n", pid != 0, value.hasPrefix("/") { result[pid] = value }
        }
        return result
    }

    // MARK: - project attribution

    /// A process running out of a hidden directory under $HOME is tooling, not
    /// a project: that directory is a version or a cache key by construction,
    /// never a name. "~/.gradle/daemon/9.0.0" -> "gradle".
    static func toolDirectory(for cwd: String) -> String? {
        let home = NSHomeDirectory()
        guard cwd.hasPrefix(home + "/.") else { return nil }
        let rest = cwd.dropFirst(home.count + 1)
        guard let first = rest.split(separator: "/").first, first.count > 1 else { return nil }
        return String(first.dropFirst())
    }

    /// Nearest ancestor with `.git`; falls back to nearest ancestor with a manifest.
    static func projectRoot(for cwd: String) -> String? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var dir = cwd
        var manifestHit: String?

        for _ in 0..<12 {
            guard dir.hasPrefix(home), dir != home, dir != "/" else { break }
            if fm.fileExists(atPath: dir + "/.git") { return dir }
            if manifestHit == nil,
               manifests.contains(where: { fm.fileExists(atPath: dir + "/" + $0) }) {
                manifestHit = dir
            }
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir { break }
            dir = parent
        }
        return manifestHit
    }

    /// A process counts as "one of my projects" when it runs out of a real
    /// working directory inside $HOME. A project manifest is a nice-to-have for
    /// naming, not a requirement — plenty of servers run from a loose script dir.
    private static func qualifiesAsProject(_ e: Entry) -> Bool {
        guard let cwd = e.cwd else { return false }
        let home = NSHomeDirectory()
        guard cwd.hasPrefix(home + "/") else { return false }

        // Build daemons and caches live in hidden directories. Without this a
        // Gradle daemon shows up as a project literally named "9.0.0".
        if toolDirectory(for: cwd) != nil { return false }

        // Sandboxed widgets, caches and app support are not projects.
        for junk in ["/Library/", "/.Trash", "/.cache/", "/Applications/"] {
            if cwd.hasPrefix(home + junk) { return false }
        }

        let name = e.command.lowercased()
        if denyCommands.contains(name) { return false }
        if denySubstrings.contains(where: { name.contains($0) }) { return false }
        let line = e.commandLine.lowercased()
        if denySubstrings.contains(where: { line.contains($0) }) { return false }
        return true
    }

    // MARK: - process control

    /// Matches known infrastructure daemons by process name or argv, so a
    /// Postgres or Docker started by launchd/brew still surfaces.
    private static func qualifiesAsService(_ e: Entry) -> Bool {
        let name = e.command.lowercased()
        if denyCommands.contains(name) { return false }
        if denySubstrings.contains(where: { name.contains($0) }) { return false }

        // Tooling daemons hold real memory, so surface them under Services
        // rather than hiding them among browser helpers.
        if e.toolName != nil { return true }

        if serviceMarkers.contains(where: { name.contains($0) }) { return true }

        // Fall back to argv — catches `python -m uvicorn`, wrapper scripts and
        // binaries invoked by absolute path.
        let exe = (e.commandLine.split(separator: " ").first.map(String.init) ?? "")
            .lowercased()
        let leaf = (exe as NSString).lastPathComponent
        return serviceMarkers.contains { leaf.contains($0) }
    }

    static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// SIGTERM, then SIGKILL after a grace period if it is still alive.
    static func terminate(_ pid: Int32, force: Bool, completion: @escaping (Bool) -> Void) {
        if force {
            kill(pid, SIGKILL)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                completion(!isAlive(pid))
            }
            return
        }
        kill(pid, SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if isAlive(pid) {
                kill(pid, SIGKILL)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    completion(!isAlive(pid))
                }
            } else {
                completion(true)
            }
        }
    }
}
