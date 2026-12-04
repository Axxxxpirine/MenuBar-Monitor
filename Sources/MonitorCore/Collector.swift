import Darwin
import Foundation

/// `ps` compte le %CPU par cœur (jusqu'à 100 % × nombre de cœurs). L'app affiche la part du Mac entier.
public enum CPUShare {
    /// Nombre de cœurs logiques (`hw.ncpu`), lu à chaque appel plutôt que codé en dur.
    public static func logicalCores() -> Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.ncpu", &count, &size, nil, 0) == 0, count > 0 else {
            return max(1, ProcessInfo.processInfo.activeProcessorCount)
        }
        return Int(count)
    }

    public static func ofMac(_ psPercent: Double, cores: Int) -> Double {
        psPercent / Double(max(1, cores))
    }
}

public enum Collector {
    static let dockerCandidates = [
        "/usr/local/bin/docker", "/opt/homebrew/bin/docker",
        "/Applications/Docker.app/Contents/Resources/bin/docker",
    ]

    /// Photographie complète (`ps`, `lsof`, `docker`). Synchrone : à appeler hors du fil principal.
    public static func snapshot(load: SystemLoad) -> Snapshot {
        let ownPID = getpid(), ownUID = getuid()
        let cores = CPUShare.logicalCores()
        let home = NSHomeDirectory()

        var rows = Parsers.ps(Shell.run("/bin/ps", ["-axo", "pid=,ppid=,uid=,%cpu=,rss=,args="])?.out ?? "")
        for index in rows.indices { rows[index].path = Paths.executablePath(rows[index].pid) }
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        func verdict(_ row: ProcRow) -> Verdict {
            Protection.verdict(path: row.path, args: row.args, pid: row.pid, uid: row.uid, ownPID: ownPID, ownUID: ownUID)
        }

        // Ports en écoute. Sans droits root, lsof ne voit que les processus de l'utilisateur.
        let lsof = Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"], timeout: 6)?.out ?? ""
        var servers: [Listener] = [], others: [Listener] = []
        let listening = Parsers.lsofListeners(lsof)
        // Services launchd : pour distinguer service et orphelin parmi les processus rattachés à launchd.
        let launchdJobs = Origin.launchdJobs()
        for (pid, entry) in listening {
            let row = byPID[pid] ?? ProcRow(pid: pid, ppid: 0, uid: ownUID, cpu: 0, rssKB: 0, args: entry.name,
                                            path: Paths.executablePath(pid))
            let name = Paths.displayName(path: row.path, args: row.args)
            let summary = Paths.summary(args: row.args, executable: row.path.isEmpty ? name : row.path)
            let cwd = Paths.cwd(pid)
            let v = verdict(row)
            let isDev = v.isAllowed && Paths.looksLikeDevServer(name: name, path: row.path, cwd: cwd, home: home)
            var listener = Listener(
                pid: pid, name: name, summary: summary == name ? nil : summary, ports: entry.ports, cwd: cwd,
                project: cwd.flatMap { Paths.project(cwd: $0, home: home) }, path: row.path, verdict: v,
                isDev: isDev, cpu: CPUShare.ofMac(row.cpu, cores: cores), rssKB: row.rssKB, command: row.args,
                startedAt: Paths.startDate(pid),
                origin: Origin.resolve(pid: pid, rows: byPID, launchdJobs: launchdJobs),
                gitBranch: isDev ? cwd.flatMap { Git.branch(forDirectory: $0) } : nil)
            if isDev, let cwd, let repo = Git.repo(forDirectory: cwd) {
                listener.repoName = repo.name
                listener.isWorktree = repo.isWorktree
            }
            if isDev { servers.append(listener) } else { others.append(listener) }
        }
        servers.sort { ($0.ports.first ?? 0) < ($1.ports.first ?? 0) }
        others.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        return Snapshot(load: load, servers: servers, otherListeners: others,
                        docker: dockerState(binary: findDocker()),
                        top: describe(topItems(rows, cores: cores, verdict: verdict), rows: byPID, launchdJobs: launchdJobs),
                        date: Date())
    }

    /// Ajoute aux entrées retenues leur origine, leur commande, leur dossier et leur heure de démarrage.
    static func describe(_ items: [TopItem], rows: [Int32: ProcRow], launchdJobs: Set<Int32>) -> [TopItem] {
        items.map { item in
            var item = item
            let pid: Int32
            switch item.target {
            case let .app(main, _): pid = main
            default: pid = item.pids.first ?? 0
            }
            item.origin = Origin.resolve(pid: pid, rows: rows, launchdJobs: launchdJobs)
            item.startedAt = Paths.startDate(pid)
            if item.isApp {
                item.command = item.id
            } else {
                item.command = rows[pid]?.args ?? ""
                item.cwd = Paths.cwd(pid)
            }
            return item
        }
    }

    /// Regroupe les processus d'une même app, puis garde les plus gourmands en CPU et en mémoire.
    /// `cpu` des entrées : part du Mac entier, en % (somme des %CPU de `ps`, comptés par cœur, divisée par `cores`).
    static func topItems(_ rows: [ProcRow], cores: Int, verdict: (ProcRow) -> Verdict) -> [TopItem] {
        var groups: [String: [ProcRow]] = [:]
        for row in rows where row.pid > 0 {
            let key = Paths.ownerApp(path: row.path) ?? "pid:\(row.pid)"
            groups[key, default: []].append(row)
        }
        var items: [TopItem] = []
        for (key, members) in groups {
            let cpu = CPUShare.ofMac(members.reduce(0) { $0 + $1.cpu }, cores: cores)
            let rss = members.reduce(0) { $0 + $1.rssKB }
            if key.hasPrefix("pid:") {
                let row = members[0]
                let name = Paths.displayName(path: row.path, args: row.args)
                let summary = Paths.summary(args: row.args, executable: row.path.isEmpty ? name : row.path)
                items.append(TopItem(
                    id: key, name: name, detail: summary == name ? nil : summary, cpu: cpu, rssKB: rss, pids: [row.pid],
                    target: .process(pid: row.pid, path: row.path), verdict: verdict(row), isApp: false))
            } else {
                // Processus principal : l'exécutable direct du bundle (Contents/MacOS), sinon le plus ancien PID.
                let mainPrefix = key + "/Contents/MacOS/"
                let main = members.filter { $0.path.hasPrefix(mainPrefix) }.min { $0.pid < $1.pid }
                    ?? members.min { $0.pid < $1.pid }!
                let name = ((key as NSString).lastPathComponent as NSString).deletingPathExtension
                let detail = members.count > 1 ? "\(members.count) processus" : nil
                items.append(TopItem(
                    id: key, name: name, detail: detail, cpu: cpu, rssKB: rss, pids: members.map(\.pid).sorted(),
                    target: .app(pid: main.pid, bundle: key), verdict: verdict(main), isApp: true))
            }
        }
        let byCPU = items.sorted { $0.cpu > $1.cpu }.prefix(40)
        let byMemory = items.sorted { $0.rssKB > $1.rssKB }.prefix(40)
        var seen = Set<String>()
        return (byCPU + byMemory).filter { seen.insert($0.id).inserted }
    }

    // MARK: Docker

    static func findDocker() -> String? {
        dockerCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func dockerState(binary: String?) -> DockerState {
        guard let binary, FileManager.default.isExecutableFile(atPath: binary) else { return .notInstalled }
        // Sans socket, inutile de lancer la commande (et d'attendre son délai).
        let sockets = [NSHomeDirectory() + "/.docker/run/docker.sock", "/var/run/docker.sock"]
        guard sockets.contains(where: { FileManager.default.fileExists(atPath: $0) }) else { return .stopped }
        guard let result = Shell.run(binary, ["ps", "--format", "{{json .}}"], timeout: 4) else {
            return .failed("Docker ne répond pas")
        }
        if result.status != 0 {
            let message = result.out.lowercased()
            if message.contains("connect") || message.contains("daemon") { return .stopped }
            return .failed(result.out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return .running(Parsers.dockerPS(result.out))
    }
}
