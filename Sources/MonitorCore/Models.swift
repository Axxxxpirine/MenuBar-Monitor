import Foundation

/// Une ligne de `ps`. `path` (exécutable réel) est rempli ensuite par `proc_pidpath`.
public struct ProcRow: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var cpu: Double
    public var rssKB: Int
    public var args: String
    public var path: String = ""
}

public enum Verdict: Codable, Equatable, Hashable, Sendable {
    case allowed
    case locked(String)

    public var isAllowed: Bool { self == .allowed }
}

public enum StopTarget: Codable, Hashable, Sendable {
    case process(pid: Int32, path: String)
    case app(pid: Int32, bundle: String)
    case container(id: String)
    /// Plusieurs processus semblables, arrêtés ensemble (« Tout arrêter »).
    case group([StopTarget])
}

public struct Container: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var image: String
    public var status: String
    public var ports: String
}

public enum DockerState: Codable, Equatable, Sendable {
    case notInstalled
    case stopped
    case running([Container])
    case failed(String)
}

public enum Pressure: String, Codable, Sendable {
    case normal, warning, critical
}

/// Charge globale : `cpu` et `memUsed` entre 0 et 1.
public struct SystemLoad: Codable, Equatable, Sendable {
    public var cpu: Double
    public var memUsed: Double
    public var pressure: Pressure

    public init(cpu: Double, memUsed: Double, pressure: Pressure) {
        self.cpu = cpu
        self.memUsed = memUsed
        self.pressure = pressure
    }
}

/// Un processus en écoute TCP.
public struct Listener: Codable, Equatable, Sendable, Identifiable {
    public var pid: Int32
    public var name: String
    public var summary: String?
    public var ports: [Int]
    public var cwd: String?
    public var project: String?
    public var path: String
    public var verdict: Verdict
    public var isDev: Bool
    /// Part du Mac entier, en %.
    public var cpu: Double
    public var rssKB: Int
    /// Ligne de commande complète.
    public var command: String = ""
    public var startedAt: Date?
    public var origin: ProcessOrigin?
    public var gitBranch: String?
    /// Nom du dépôt git (le dépôt principal pour un worktree).
    public var repoName: String?
    public var isWorktree: Bool = false

    public var id: Int32 { pid }
    public var target: StopTarget { .process(pid: pid, path: path) }
}

/// Une entrée de la liste des processus gourmands : un processus seul, ou tous les processus d'une même app.
public struct TopItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var detail: String?
    /// Part du Mac entier, en % (et non le %CPU par cœur de `ps`).
    public var cpu: Double
    public var rssKB: Int
    public var pids: [Int32]
    public var target: StopTarget
    public var verdict: Verdict
    /// Vrai pour une app à fenêtres : on lui demande de se fermer comme avec ⌘Q.
    public var isApp: Bool
    /// Qui l'a lancé (processus principal pour une app).
    public var origin: ProcessOrigin?
    /// Ligne de commande (processus seul) ou chemin du bundle (app).
    public var command: String = ""
    public var cwd: String?
    public var startedAt: Date?
}

public struct Snapshot: Codable, Equatable, Sendable {
    public var load: SystemLoad
    public var servers: [Listener]
    public var otherListeners: [Listener]
    public var docker: DockerState
    public var top: [TopItem]
    public var date: Date
}
