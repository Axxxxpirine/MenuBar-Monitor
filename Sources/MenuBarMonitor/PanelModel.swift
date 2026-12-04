import Foundation
import MonitorCore

/// Ce que montre la fenêtre : tout, les serveurs locaux (tous lanceurs confondus) ou un lanceur.
enum WindowScope: Hashable {
    case all, servers
    case launcher(Launcher)

    var launcher: Launcher? { if case let .launcher(launcher) = self { return launcher }; return nil }
}

enum RowState: Equatable {
    case confirming
    case stopping
    case canForce
    case failed(String)
}

@MainActor
final class PanelModel: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var load: SystemLoad
    /// Ordre des lignes (panneau et fenêtre), retenu d'une ouverture à l'autre.
    @Published var sortOrder: EntrySort = EntrySort(rawValue: UserDefaults.standard.string(forKey: "sortOrder") ?? "")
        ?? .cpu {
        didSet { UserDefaults.standard.set(sortOrder.rawValue, forKey: "sortOrder") }
    }
    @Published private(set) var states: [StopTarget: RowState] = [:]
    /// Entrées rangées par lanceur, recalculées à chaque photographie.
    @Published private(set) var entries: [Entry] = []
    /// Fenêtre : choix de la barre latérale, ligne choisie et recherche.
    @Published var scope: WindowScope = .all
    @Published var selectedEntryID: String?
    @Published var search = ""

    let sampler: LoadSampler
    private var timer: Timer?
    private var refreshing = false

    init(sampler: LoadSampler, snapshot: Snapshot? = nil) {
        self.sampler = sampler
        self.snapshot = snapshot
        self.load = snapshot?.load ?? SystemLoad(cpu: 0, memUsed: 0, pressure: .normal)
        self.entries = snapshot.map(Entries.build) ?? []
    }

    func entries(for launcher: Launcher) -> [Entry] { entries.filter { $0.launcher == launcher } }

    /// Serveurs de dev, conteneurs aux ports publiés, apps et processus qui écoutent sur un port.
    var localServers: [Entry] { Entries.localServers(entries) }

    /// Entrées de la fenêtre : choix de la barre latérale, recherche (titre, nom, projet, port, commande), tri.
    var visibleEntries: [Entry] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let pool = scope == .servers ? localServers : entries
        let filtered = pool.filter { entry in
            if let launcher = scope.launcher, entry.launcher != launcher { return false }
            guard !query.isEmpty else { return true }
            let haystack = [entry.title, entry.technicalName, entry.project ?? "", entry.command, entry.subtitle,
                            entry.launcher.label] + entry.ports.map(String.init)
            return haystack.contains { $0.lowercased().contains(query) }
        }
        return Entries.sorted(filtered, by: sortOrder)
    }

    var selectedEntry: Entry? { entries.first { $0.id == selectedEntryID } }

    // MARK: Rafraîchissement (seulement panneau ouvert)

    /// Ce qui est affiché (panneau, fenêtre) : le rafraîchissement ne tourne que si l'un d'eux est visible.
    private(set) var viewers: Set<String> = []

    func setVisible(_ viewer: String, _ visible: Bool) {
        let wasIdle = viewers.isEmpty
        if visible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        if wasIdle, !viewers.isEmpty {
            refresh()
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        } else if viewers.isEmpty {
            timer?.invalidate()
            timer = nil
            // Les confirmations en attente n'ont plus de sens une fois tout fermé.
            states = states.filter { $0.value != .confirming }
        }
    }

    var isRefreshing: Bool { timer != nil }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        let sampler = self.sampler
        Task.detached(priority: .utility) {
            let load = sampler.sample()
            let snapshot = Collector.snapshot(load: load)
            await MainActor.run {
                self.snapshot = snapshot
                self.entries = Entries.build(snapshot)
                self.load = load
                self.refreshing = false
            }
        }
    }

    // MARK: Arrêt

    func state(_ target: StopTarget) -> RowState? { states[target] }

    func tap(_ target: StopTarget, confirm: Bool) {
        if confirm { states[target] = .confirming } else { perform(target) }
    }

    func cancel(_ target: StopTarget) { states[target] = nil }

    func perform(_ target: StopTarget) {
        states[target] = .stopping
        Task.detached(priority: .userInitiated) {
            let result = Stopper.stop(target)
            await MainActor.run { self.handle(result, for: target) }
        }
    }

    func force(_ target: StopTarget) {
        guard Self.processes(of: target) != nil else { return }
        states[target] = .stopping
        Task.detached(priority: .userInitiated) {
            let result = Self.forceNow(target)
            await MainActor.run { self.handle(result, for: target) }
        }
    }

    /// PID et vérification de chaque processus d'une cible ; `nil` pour un conteneur (Docker force lui-même).
    nonisolated static func processes(of target: StopTarget) -> [StopTarget]? {
        switch target {
        case .process, .app: return [target]
        case .container: return nil
        case let .group(members): return members.flatMap { processes(of: $0) ?? [] }
        }
    }

    /// SIGKILL sur chaque processus encore vivant, après avoir vérifié qu'il s'agit toujours du même exécutable.
    nonisolated static func forceNow(_ target: StopTarget) -> StopResult {
        var results: [StopResult] = []
        for member in processes(of: target) ?? [] {
            let pid: Int32
            switch member {
            case let .process(p, _), let .app(p, _): pid = p
            default: continue
            }
            if Stopper.isGone(pid) { continue }
            let path = Paths.executablePath(pid)
            let unchanged: Bool
            switch member {
            case let .process(_, expected): unchanged = expected == path
            case let .app(_, bundle): unchanged = Paths.appBundle(of: path) == bundle
            default: unchanged = false
            }
            results.append(unchanged ? Stopper.force(pid: pid, path: path) : .refused("Le processus a changé"))
        }
        return results.first { $0 != .stopped } ?? .stopped
    }

    private func handle(_ result: StopResult, for target: StopTarget) {
        switch result {
        case .stopped:
            states[target] = nil
            refresh()
        case .stillRunning:
            states[target] = .canForce
        case let .refused(message), let .failed(message):
            states[target] = .failed(message)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                MainActor.assumeIsolated {
                    if case .failed = self?.states[target] { self?.states[target] = nil }
                }
            }
            refresh()
        }
    }
}
