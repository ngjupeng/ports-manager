import Foundation

/// Hosts come from ~/.ssh/config rather than from a form in this app.
///
/// That file is where keys, users and jump hosts already live, so reading it
/// means Ports Manager never stores a credential of its own: every tunnel is
/// launched as `ssh <alias>` and the real ssh client resolves the rest.
enum SSHConfig {

    struct Host {
        var alias: String
        var hostName: String?

        var subtitle: String { hostName ?? alias }
    }

    static func hosts() -> [Host] {
        let path = NSHomeDirectory() + "/.ssh/config"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }

        var result: [Host] = []
        var current: Host?

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            // Keywords are case-insensitive and may be separated by "=" or space.
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard let keyword = parts.first?.lowercased(), parts.count >= 2 else { continue }
            let value = parts.dropFirst().joined(separator: " ")

            switch keyword {
            case "host":
                if let host = current { result.append(host) }
                current = nil
                // "Host *" and other patterns are defaults, not connectable hosts.
                for alias in parts.dropFirst() where !alias.contains("*") && !alias.contains("?") {
                    if let host = current { result.append(host) }
                    current = Host(alias: String(alias), hostName: nil)
                }
            case "hostname":
                current?.hostName = value
            default:
                continue
            }
        }
        if let host = current { result.append(host) }

        // Keep the file's own order; it reflects how often each host is used.
        var seen = Set<String>()
        return result.filter { seen.insert($0.alias).inserted }
    }
}

/// A failure the user can read: ssh's own first line of complaint, not a
/// generic code. `String` cannot conform to `Error`, so it travels in this.
struct SSHFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Asks a remote machine what it is listening on, so a forward can be picked
/// from a list instead of remembered. This is the half of VS Code's ports
/// panel that makes it usable without knowing the port up front.
enum RemotePorts {

    struct Listener: Identifiable {
        var port: Int
        var process: String?
        var id: Int { port }

        var display: String { process.map { "\(port)  \($0)" } ?? "\(port)" }
    }

    /// Ports that are infrastructure on any Linux box and never the thing you
    /// came to look at.
    private static let uninteresting: Set<Int> = [22, 25, 53, 111, 631, 5353]

    /// `ss` on anything modern, `netstat` on older images, `lsof` as a last
    /// resort. Whichever answers first is parsed by the same tolerant parser.
    static func discover(host: String) -> Result<[Listener], SSHFailure> {
        let remoteCommand = """
        (command -v ss >/dev/null 2>&1 && ss -ltnpH) \
        || (command -v netstat >/dev/null 2>&1 && netstat -ltnp 2>/dev/null) \
        || lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null
        """

        // The command goes over as one argument and the remote login shell
        // parses it, so there is no local quoting to get wrong.
        let result = SSHRunner.run(
            args: ["-o", "BatchMode=yes",
                   "-o", "ConnectTimeout=8",
                   "-o", "StrictHostKeyChecking=accept-new",
                   host, remoteCommand],
            timeout: 20)

        switch result {
        case .failure(let message):
            return .failure(message)
        case .success(let output):
            let listeners = parse(output)
            if listeners.isEmpty {
                return .failure(SSHFailure("Connected, but nothing was listening on TCP."))
            }
            return .success(listeners)
        }
    }

    /// One parser for three output formats. All of them put the local address
    /// before the peer address, so the first `addr:port` token on a LISTEN line
    /// is the port being served.
    static func parse(_ output: String) -> [Listener] {
        var found: [Int: String?] = [:]

        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine)
            guard line.uppercased().contains("LISTEN") else { continue }

            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let address = tokens.first(where: { isSocketAddress(String($0)) }),
                  let port = port(fromSocket: String(address)),
                  !uninteresting.contains(port)
            else { continue }

            // `lsof` leads with the process name; `ss` and `netstat` lead with
            // a state or a protocol, which would otherwise be shown as the
            // name of every unattributed port.
            let head = String(tokens.first ?? "").lowercased()
            let leadsWithState = ["listen", "tcp", "tcp4", "tcp6", "udp", "proto"].contains(head)
            let name = processName(in: line) ?? (leadsWithState ? nil : String(tokens.first ?? ""))

            // A port bound on several interfaces appears twice; keep the first
            // reading that carried a process name.
            if found[port] == nil || (found[port] ?? nil) == nil {
                found[port] = (name?.isEmpty ?? true) ? nil : name
            }
        }

        return found
            .map { Listener(port: $0.key, process: $0.value) }
            .sorted { $0.port < $1.port }
    }

    /// "0.0.0.0:3000", "127.0.0.1:5173", "*:8080", "[::]:9090"
    private static func isSocketAddress(_ token: String) -> Bool {
        guard let idx = token.lastIndex(of: ":"), Int(token[token.index(after: idx)...]) != nil
        else { return false }
        let head = token[..<idx]
        return !head.isEmpty && (head.allSatisfy { "0123456789.*:[]%abcdefABCDEF".contains($0) })
    }

    private static func port(fromSocket token: String) -> Int? {
        guard let idx = token.lastIndex(of: ":") else { return nil }
        return Int(token[token.index(after: idx)...])
    }

    /// `ss`: users:(("node",pid=812,fd=20)). `netstat`: 812/node. `lsof`: leading column.
    private static func processName(in line: String) -> String? {
        if let range = line.range(of: "((\"") {
            let rest = line[range.upperBound...]
            if let end = rest.firstIndex(of: "\"") { return String(rest[..<end]) }
        }
        for token in line.split(separator: " ") where token.contains("/") {
            let parts = token.split(separator: "/", maxSplits: 1)
            if parts.count == 2, Int(parts[0]) != nil, !parts[1].isEmpty {
                return String(parts[1])
            }
        }
        return nil
    }
}

/// Runs a one-shot ssh command and separates "ssh itself failed" from
/// "the remote command said something", so the UI can show the real reason
/// instead of an empty list.
enum SSHRunner {
    static let executable = "/usr/bin/ssh"

    static func run(args: [String], timeout: TimeInterval) -> Result<String, SSHFailure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        process.environment = TunnelEnvironment.value

        do { try process.run() } catch { return .failure(SSHFailure("Could not run ssh: \(error.localizedDescription)")) }

        var stdout = Data(), stderr = Data()
        let lock = NSLock()
        let group = DispatchGroup()
        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                lock.lock()
                if isOut { stdout = data } else { stderr = data }
                lock.unlock()
                group.leave()
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning {
            process.terminate()
            return .failure(SSHFailure("Timed out after \(Int(timeout))s."))
        }
        _ = group.wait(timeout: .now() + 2)

        lock.lock()
        let text = String(decoding: stdout, as: UTF8.self)
        let errorText = String(decoding: stderr, as: UTF8.self)
        lock.unlock()

        if process.terminationStatus != 0 && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(SSHFailure(firstMeaningfulLine(errorText)
                ?? "ssh exited with status \(process.terminationStatus)."))
        }
        return .success(text)
    }

    /// ssh is chatty on failure; the first non-banner line is the diagnosis.
    static func firstMeaningfulLine(_ text: String) -> String? {
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("Warning: Permanently added") { continue }
            if trimmed.hasPrefix("debug") { continue }
            return trimmed
        }
        return nil
    }
}

/// A GUI app launched by launchd inherits almost no environment, and ssh needs
/// SSH_AUTH_SOCK to reach the agent. macOS publishes it per-user, so ask
/// launchctl for it when our own environment came up empty.
enum TunnelEnvironment {
    static let value: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"].map { $0 + ":" } ?? "") + "/usr/bin:/bin:/usr/sbin:/sbin"
        if env["SSH_AUTH_SOCK"] == nil {
            let socket = Shell.run("/bin/launchctl", ["getenv", "SSH_AUTH_SOCK"], timeout: 2)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !socket.isEmpty { env["SSH_AUTH_SOCK"] = socket }
        }
        env["HOME"] = NSHomeDirectory()
        return env
    }()
}
