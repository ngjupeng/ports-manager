import SwiftUI

/// Owns the scan loop and publishes results to the panel.
@MainActor
final class PortsModel: ObservableObject {
    @Published private(set) var projects: [Entry] = []
    @Published private(set) var services: [Entry] = []
    @Published private(set) var others: [Entry] = []
    @Published var showAll: Bool = UserDefaults.standard.bool(forKey: "showAllListeners") {
        didSet { UserDefaults.standard.set(showAll, forKey: "showAllListeners") }
    }

    private let history = HistoryStore()
    private var timer: Timer?
    private var scanning = false

    /// Largest resident size in the visible list, so memory bars are relative
    /// to the heaviest thing currently running rather than an absolute scale.
    var memoryCeiling: Int {
        max((projects + services).compactMap(\.memoryKB).max() ?? 1, 1)
    }

    var visibleCount: Int {
        projects.count + services.count + (showAll ? others.count : 0)
    }

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        let history = self.history
        Task.detached(priority: .utility) {
            let all = Scanner.scan(history: history)
            await MainActor.run {
                self.projects = all.filter(\.isProject)
                self.services = all.filter(\.isService)
                self.others   = all.filter { !$0.isProject && !$0.isService }
                self.scanning = false
            }
        }
    }

    /// Direct assignment for the offscreen renderer, which has no run loop.
    func setForPreview(projects: [Entry], services: [Entry], others: [Entry]) {
        self.projects = projects
        self.services = services
        self.others = others
    }

    func terminate(_ entry: Entry, force: Bool) {
        Scanner.terminate(entry.pid, force: force) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
}

// MARK: - Preview support (used by the offscreen renderer in .debug)

extension PortsModel {
    func loadForPreview(projects: [Entry], services: [Entry]) {
        setForPreview(projects: projects, services: services, others: [])
    }

    func scanSynchronouslyForPreview() {
        let all = Scanner.scan(history: HistoryStore())
        setForPreview(projects: all.filter(\.isProject),
                      services: all.filter(\.isService),
                      others: all.filter { !$0.isProject && !$0.isService })
    }
}
