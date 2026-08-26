import Foundation

/// One local port wired to a port on a remote machine, the way VS Code's
/// "Forwarded Ports" panel does it, minus VS Code.
struct Forward: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var host: String            // ssh alias from ~/.ssh/config, or user@host
    var label: String = ""      // "api", "vite", free text, purely for the row
    var remoteBind: String = "127.0.0.1"  // what the far end connects to
    var remotePort: Int
    var localPort: Int
    var autoStart: Bool = true

    /// Empty when unnamed: the route column already shows the port, and
    /// "port 6500" only crowds the name out of the row.
    var displayLabel: String { label }
    var localURL: String { "http://localhost:\(localPort)" }
    var routeText: String { "\(remotePort) \u{2192} \(localPort)" }

    /// The exact `-L` argument, which doubles as the fingerprint for finding
    /// leftover ssh processes from a previous run of the app.
    var forwardSpec: String { "127.0.0.1:\(localPort):\(remoteBind):\(remotePort)" }
}

enum TunnelState: Equatable {
    case off
    case connecting
    case connected
    case retrying(String)
    case failed(String)

    var isLive: Bool { self == .connected }

    var text: String {
        switch self {
        case .off: return "off"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .retrying: return "reconnecting"
        case .failed: return "failed"
        }
    }

    var detail: String? {
        switch self {
        case .retrying(let reason), .failed(let reason): return reason
        default: return nil
        }
    }
}

/// PIDs of ssh processes this app started. The local scanner hides them: a
/// forward is already shown as its own row, and a second mystery row called
/// "ssh" holding the same port is just noise.
enum TunnelRegistry {
    private static var pids = Set<Int32>()
    private static let lock = NSLock()

    static func add(_ pid: Int32) { lock.lock(); pids.insert(pid); lock.unlock() }
    static func remove(_ pid: Int32) { lock.lock(); pids.remove(pid); lock.unlock() }
    static func contains(_ pid: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pids.contains(pid)
    }
}

@MainActor
final class TunnelManager: ObservableObject {
    static let shared = TunnelManager()

    @Published private(set) var forwards: [Forward] = []
    @Published private(set) var states: [UUID: TunnelState] = [:]
    @Published private(set) var connectedSince: [UUID: Date] = [:]
    /// Forwards whose local end answered HTTP. A forwarded Postgres should not
    /// be offered a browser link it can only fail to open.
    @Published private(set) var servesHTTP: Set<UUID> = []

    private var processes: [UUID: Process] = [:]
    private var stderrTail: [UUID: String] = [:]
    private var attempts: [UUID: Int] = [:]
    private var stopping = Set<UUID>()
    private var retryTasks: [UUID: Task<Void, Never>] = [:]

    private let store = ForwardStore()

    private init() {
        forwards = store.load()
        for forward in forwards { states[forward.id] = .off }
    }

    var liveCount: Int { states.values.filter(\.isLive).count }

    /// Uptime is derived from a stored date, so the row only redraws when
    /// something tells SwiftUI to look again.
    func republish() {
        guard !connectedSince.isEmpty else { return }
        objectWillChange.send()
    }

    func state(_ forward: Forward) -> TunnelState { states[forward.id] ?? .off }

    // MARK: - lifecycle

    /// Called once at launch. Anything left over from a previous run is killed
    /// first, otherwise its `-L` bind holds the port our new ssh wants.
    func restoreOnLaunch() {
        reapOrphans()
        for forward in forwards where forward.autoStart { start(forward) }
    }

    func stopAll() {
        for (id, process) in processes {
            stopping.insert(id)
            if process.isRunning { process.terminate() }
        }
    }

    // MARK: - editing

    func add(_ forward: Forward) {
        forwards.append(forward)
        states[forward.id] = .off
        persist()
        start(forward)
    }

    func update(_ forward: Forward) {
        guard let index = forwards.firstIndex(where: { $0.id == forward.id }) else { return }
        let wasRunning = state(forwards[index]).isLive || state(forwards[index]) == .connecting
        stop(forwards[index])
        forwards[index] = forward
        persist()
        if wasRunning { startOnceFree(forward) }
    }

    func remove(_ forward: Forward) {
        stop(forward)
        forwards.removeAll { $0.id == forward.id }
        states[forward.id] = nil
        connectedSince[forward.id] = nil
        persist()
    }

    func setAutoStart(_ forward: Forward, _ on: Bool) {
        guard let index = forwards.firstIndex(where: { $0.id == forward.id }) else { return }
        forwards[index].autoStart = on
        persist()
    }

    private func persist() { store.save(forwards) }

    // MARK: - running

    func toggle(_ forward: Forward) {
        switch state(forward) {
        case .off, .failed: start(forward)
        default: stop(forward)
        }
    }

    func restart(_ forward: Forward) {
        stop(forward)
        startOnceFree(forward)
    }

    /// `stop` only sends SIGTERM: the process stays in `processes` until its
    /// termination handler runs, and `start` refuses to launch while it is
    /// there. Starting immediately after stopping therefore did nothing at
    /// all, which is how editing a live forward left it switched off.
    private func startOnceFree(_ forward: Forward) {
        states[forward.id] = .connecting
        Task { [weak self] in
            for _ in 0..<40 {
                guard let self else { return }
                if self.processes[forward.id] == nil { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            // The old ssh has exited; give the kernel a moment to release the
            // local bind before the new one asks for it.
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, self.processes[forward.id] == nil else { return }
            self.start(forward)
        }
    }

    func start(_ forward: Forward) {
        guard processes[forward.id] == nil else { return }
        stopping.remove(forward.id)
        retryTasks[forward.id]?.cancel()
        retryTasks[forward.id] = nil

        if let holder = PortCheck.occupant(port: forward.localPort) {
            states[forward.id] = .failed("Local port \(forward.localPort) is taken by \(holder).")
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: SSHRunner.executable)
        process.arguments = [
            "-N",                                   // no remote command, just the tunnel
            "-T",                                   // no pty
            "-o", "ExitOnForwardFailure=yes",       // fail loudly instead of connecting uselessly
            "-o", "BatchMode=yes",                  // a hidden password prompt would hang forever
            "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "-L", forward.forwardSpec,
            forward.host,
        ]
        process.environment = TunnelEnvironment.value
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice

        let errorPipe = Pipe()
        process.standardError = errorPipe
        let id = forward.id
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            guard !text.isEmpty else { return }
            Task { @MainActor in TunnelManager.shared.recordStderr(id: id, text: text) }
        }

        process.terminationHandler = { finished in
            Task { @MainActor in
                TunnelManager.shared.processDidExit(id: id, status: finished.terminationStatus)
            }
        }

        do {
            try process.run()
        } catch {
            states[forward.id] = .failed("Could not launch ssh: \(error.localizedDescription)")
            return
        }

        processes[forward.id] = process
        TunnelRegistry.add(process.processIdentifier)
        states[forward.id] = .connecting
        stderrTail[forward.id] = nil
        waitUntilBound(forward)
    }

    func stop(_ forward: Forward) {
        retryTasks[forward.id]?.cancel()
        retryTasks[forward.id] = nil
        attempts[forward.id] = 0
        connectedSince[forward.id] = nil

        guard let process = processes[forward.id] else {
            states[forward.id] = .off
            return
        }
        stopping.insert(forward.id)
        if process.isRunning { process.terminate() }
        states[forward.id] = .off
    }

    /// ssh with `-N` says nothing on success, so readiness is measured the way
    /// a browser would measure it: by whether the local port accepts a
    /// connection. `ExitOnForwardFailure` guarantees the alternative is an exit.
    private func waitUntilBound(_ forward: Forward) {
        let id = forward.id
        let port = forward.localPort
        Task { [weak self] in
            for _ in 0..<40 {                       // up to ~12s
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self else { return }
                guard self.processes[id] != nil, self.states[id] == .connecting else { return }
                let bound = await Task.detached(priority: .utility) {
                    PortCheck.canConnect(port: port)
                }.value
                if bound {
                    guard self.states[id] == .connecting else { return }
                    self.states[id] = .connected
                    self.connectedSince[id] = Date()
                    self.attempts[id] = 0
                    let isHTTP = await Task.detached(priority: .utility) {
                        HTTPProbe.probeOnce(port: port)
                    }.value
                    if isHTTP { self.servesHTTP.insert(id) } else { self.servesHTTP.remove(id) }
                    return
                }
            }
            guard let self, self.states[id] == .connecting else { return }
            self.states[id] = .failed("ssh connected but never bound port \(port).")
        }
    }

    private func recordStderr(id: UUID, text: String) {
        let existing = stderrTail[id] ?? ""
        // Channel-open failures are routine noise: they mean the remote port
        // was idle at that instant, not that the tunnel is broken.
        let lines = (existing + text)
            .split(separator: "\n")
            .filter { !$0.contains("open failed") && !$0.contains("Warning: Permanently added") }
            .suffix(4)
        stderrTail[id] = lines.joined(separator: "\n")
    }

    private func processDidExit(id: UUID, status: Int32) {
        if let process = processes[id] {
            TunnelRegistry.remove(process.processIdentifier)
            (process.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        }
        processes[id] = nil
        connectedSince[id] = nil
        servesHTTP.remove(id)

        if stopping.remove(id) != nil {
            states[id] = .off
            return
        }
        guard forwards.contains(where: { $0.id == id }) else { return }

        let reason = SSHRunner.firstMeaningfulLine(stderrTail[id] ?? "")
            ?? "ssh exited with status \(status)."

        // Authentication and host-key problems will not fix themselves, so
        // retrying just burns the connection until someone reads the message.
        if isFatal(reason) {
            states[id] = .failed(reason)
            return
        }

        let attempt = (attempts[id] ?? 0) + 1
        attempts[id] = attempt
        let delay = min(pow(2.0, Double(min(attempt, 5))), 30.0)   // 2, 4, 8, 16, 30s
        states[id] = .retrying(reason)

        retryTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            guard let current = self.forwards.first(where: { $0.id == id }) else { return }
            if case .retrying = self.state(current) { self.start(current) }
        }
    }

    private func isFatal(_ reason: String) -> Bool {
        let lower = reason.lowercased()
        return lower.contains("permission denied")
            || lower.contains("host key verification failed")
            || lower.contains("no such file or directory")
            || lower.contains("could not resolve hostname")
            || lower.contains("address already in use")
    }

    /// A force-quit leaves the ssh children running and holding their local
    /// ports. Match them by the exact `-L` spec and clear them out.
    private func reapOrphans() {
        guard !forwards.isEmpty else { return }
        let specs = Set(forwards.map(\.forwardSpec))
        let raw = Shell.run("/bin/ps", ["-axo", "pid=,command="])
        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "),
                  let pid = Int32(trimmed[..<space]) else { continue }
            let command = String(trimmed[space...])
            guard command.contains("ssh "), command.contains(" -L ") else { continue }
            guard specs.contains(where: { command.contains($0) }) else { continue }
            kill(pid, SIGTERM)
        }
    }
}

/// Persists forwards next to the existing history file.
final class ForwardStore {
    private let url: URL

    init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PortsManager", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = base.appendingPathComponent("forwards.json")
    }

    func load() -> [Forward] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Forward].self, from: data)
        else { return [] }
        return decoded
    }

    func save(_ forwards: [Forward]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(forwards) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Local port arithmetic: is it free, who has it, and which one to suggest.
enum PortCheck {

    static func canConnect(port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    static func isFree(_ port: Int) -> Bool { !canConnect(port: port) }

    /// The process name holding a port, for an error a person can act on.
    static func occupant(port: Int) -> String? {
        guard canConnect(port: port) else { return nil }
        let raw = Shell.run("/usr/sbin/lsof",
                            ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "c"], timeout: 4)
        for line in raw.split(separator: "\n") where line.hasPrefix("c") {
            return String(line.dropFirst())
        }
        return "another process"
    }

    /// Prefer the remote port number itself, so 3000 on the VM stays 3000
    /// locally when nothing is in the way. Otherwise take the next free port
    /// from 5300, which is above the range macOS ControlCenter squats on.
    static func suggestLocal(for remotePort: Int, avoiding taken: Set<Int>) -> Int {
        if remotePort >= 1024, !taken.contains(remotePort), isFree(remotePort) { return remotePort }
        for port in 5300...5399 where !taken.contains(port) && isFree(port) { return port }
        for port in 5400...5499 where !taken.contains(port) && isFree(port) { return port }
        return remotePort
    }
}

// MARK: - Preview support (used by the offscreen renderer in .debug)

extension TunnelManager {
    /// Injects rows without touching ssh, so the renderer can draw every
    /// state. Same reason PortsModel has one: the panel is verified by
    /// looking at it, not by reasoning about it.
    func loadForPreview(_ rows: [(Forward, TunnelState, Date?)]) {
        forwards = rows.map(\.0)
        states = Dictionary(uniqueKeysWithValues: rows.map { ($0.0.id, $0.1) })
        servesHTTP = Set(rows.filter { $0.1.isLive }.map { $0.0.id })
        connectedSince = Dictionary(uniqueKeysWithValues:
            rows.compactMap { row in row.2.map { (row.0.id, $0) } })
    }

    /// Live render: real forwards from disk, with the state inferred from
    /// whether the local port currently answers.
    func loadFromDiskForPreview() {
        forwards = ForwardStore().load()
        for forward in forwards {
            let live = PortCheck.canConnect(port: forward.localPort)
            states[forward.id] = live ? .connected : .off
            if live {
                connectedSince[forward.id] = Date().addingTimeInterval(-3_720)
                if HTTPProbe.probeOnce(port: forward.localPort) { servesHTTP.insert(forward.id) }
            }
        }
    }
}
