import Foundation

enum Shell {
    /// Runs a command and returns stdout. Never throws; returns "" on failure.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 8) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args

        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice

        do { try proc.run() } catch { return "" }

        // Drain on a background queue so a large pipe can never deadlock the wait.
        var data = Data()
        let lock = NSLock()
        let drain = DispatchQueue(label: "portsmanager.drain")
        drain.async {
            let chunk = out.fileHandleForReading.readDataToEndOfFile()
            lock.lock(); data = chunk; lock.unlock()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if proc.isRunning {
            proc.terminate()
            return ""
        }
        drain.sync {}
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
