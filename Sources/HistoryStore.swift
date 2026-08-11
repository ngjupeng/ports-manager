import Foundation

/// Remembers the first time PortsManager ever saw a project serving a port.
/// Lives at ~/Library/Application Support/PortsManager/history.json
final class HistoryStore {
    private struct Record: Codable {
        var firstSeen: Date
        var lastSeen: Date
    }

    private var records: [String: Record] = [:]
    private let url: URL
    private let queue = DispatchQueue(label: "portsmanager.history")

    init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PortsManager", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = base.appendingPathComponent("history.json")
        load()
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode([String: Record].self, from: data)
        else { return }
        records = decoded
    }

    private func persist() {
        let snapshot = records
        queue.async { [url] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Returns the earliest known start for this project, recording it if new.
    /// `started` is the current process's launch time — if it predates what we
    /// have stored (we were installed later), it wins.
    @discardableResult
    func firstSeen(project: String, started: Date?) -> Date {
        let now = Date()
        let candidate = started ?? now
        if var existing = records[project] {
            if candidate < existing.firstSeen { existing.firstSeen = candidate }
            existing.lastSeen = now
            records[project] = existing
            persist()
            return existing.firstSeen
        }
        records[project] = Record(firstSeen: candidate, lastSeen: now)
        persist()
        return candidate
    }

    func reset() {
        records.removeAll()
        persist()
    }
}

extension HistoryStore {
    static let dateText: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}
