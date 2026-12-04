import Foundation

/// Une ligne du panneau ou de la fenêtre : serveur, port d'app, processus (seul ou groupe), app ou conteneur.
public struct Entry: Identifiable, Equatable, Sendable {
    public enum Kind: Int, Comparable, Sendable {
        case server, process, app, port, container
        public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var id: String
    public var kind: Kind
    public var launcher: Launcher
    /// Nom lisible (« Site Atelier »).
    public var title: String
    /// Nom du processus ou de l'app (« vite », « pypy3 »).
    public var technicalName: String
    /// Ce qu'on lit sous le titre (« localhost:5173 · il y a 25 min »).
    public var subtitle: String
    /// Ce que c'est et ce que provoque l'arrêt.
    public var explanation: String
    /// Part du Mac entier, en %.
    public var cpu: Double
    public var rssKB: Int
    public var ports: [Int]
    public var url: URL?
    /// Nombre de processus regroupés (1 pour une entrée simple ; nombre de processus d'une app).
    public var count: Int
    public var target: StopTarget
    public var verdict: Verdict
    /// Arrêt avec confirmation dans la ligne.
    public var confirm: Bool
    public var origin: ProcessOrigin?
    public var command: String
    public var cwd: String?
    public var project: String?
    public var branch: String?
    public var startedAt: Date?
    public var pids: [Int32]
    /// Plusieurs processus semblables réunis (« 6 scripts Python replay.py »).
    public var isGroup: Bool { if case .group = target { return true }; return false }

    /// Assez important pour le panneau : un serveur, un conteneur, ou au moins 1 % du CPU ou 300 Mo.
    public var isNotable: Bool {
        kind == .server || kind == .container || cpu >= 1 || rssKB >= 300 * 1024
    }
}

/// Ordre des lignes : alphabétique, CPU décroissant ou mémoire décroissante.
public enum EntrySort: String, CaseIterable, Sendable {
    case name, cpu, memory
}

extension Entry {
    /// CPU (part du Mac, en %) plus mémoire (part de la mémoire du Mac, en %) : un processus à 20 % du CPU et un
    /// autre qui occupe 20 % de la mémoire pèsent autant. Sert seulement à choisir les lignes à montrer en tri A–Z.
    public func consumption(physicalMemoryKB: Double) -> Double {
        cpu + Double(rssKB) / max(1, physicalMemoryKB) * 100
    }
}

public enum Entries {
    public static func sorted(_ entries: [Entry], by order: EntrySort) -> [Entry] {
        let byName: (Entry, Entry) -> Bool = { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        switch order {
        case .name:
            return entries.sorted(by: byName)
        case .cpu:
            return entries.sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : byName($0, $1) }
        case .memory:
            return entries.sorted { $0.rssKB != $1.rssKB ? $0.rssKB > $1.rssKB : byName($0, $1) }
        }
    }

    /// Les `count` lignes à montrer quand la place manque, dans l'ordre du tri : les plus lourdes en CPU ou en
    /// mémoire selon le tri, et en A–Z les plus lourdes tous critères confondus (CPU et mémoire réunis).
    public static func top(_ entries: [Entry], _ count: Int, by order: EntrySort,
                           physicalMemoryKB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1024) -> [Entry] {
        guard order == .name else { return Array(sorted(entries, by: order).prefix(count)) }
        let heaviest = entries.sorted {
            $0.consumption(physicalMemoryKB: physicalMemoryKB) > $1.consumption(physicalMemoryKB: physicalMemoryKB)
        }
        return sorted(Array(heaviest.prefix(count)), by: .name)
    }

    /// Toutes les entrées, rangées par lanceur, puis par genre (serveurs d'abord), puis par CPU décroissant.
    public static func build(_ snapshot: Snapshot) -> [Entry] {
        let now = snapshot.date
        var entries: [Entry] = []
        var serverIndex: [Int32: Int] = [:]

        for listener in snapshot.servers {
            serverIndex[listener.pid] = entries.count
            entries.append(server(listener, now: now))
        }

        var portsByPID: [Int32: Listener] = [:]
        for listener in snapshot.otherListeners { portsByPID[listener.pid] = listener }

        var singles: [TopItem] = []
        for item in snapshot.top {
            if item.isApp {
                let ports = item.pids.flatMap { pid in portsByPID.removeValue(forKey: pid)?.ports ?? [] }.sorted()
                entries.append(app(item, ports: ports, now: now))
            } else if item.pids.count == 1, let index = serverIndex[item.pids[0]] {
                // Serveur aussi parmi les gourmands : une seule ligne, avec les chiffres les plus récents.
                entries[index].cpu = item.cpu
                entries[index].rssKB = item.rssKB
            } else if item.pids.count == 1, let listener = portsByPID.removeValue(forKey: item.pids[0]) {
                var entry = process(item, now: now)
                entry.ports = listener.ports
                entries.append(entry)
            } else {
                singles.append(item)
            }
        }
        entries += groupedProcesses(singles, now: now)
        entries += portsByPID.values.map { port($0, now: now) }

        if case let .running(containers) = snapshot.docker {
            entries += containers.map(container)
        }

        let order = Dictionary(uniqueKeysWithValues: Launcher.allCases.enumerated().map { ($1, $0) })
        return entries.sorted {
            if $0.launcher != $1.launcher { return order[$0.launcher]! < order[$1.launcher]! }
            if $0.kind != $1.kind { return $0.kind < $1.kind }
            if $0.cpu != $1.cpu { return $0.cpu > $1.cpu }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Lanceurs présents, dans l'ordre d'affichage des groupes. En A–Z : l'ordre fixe (Claude, Codex… macOS).
    /// En tri CPU ou Mémoire : du groupe le plus gourmand au moins gourmand, sinon un gros consommateur (Spotlight,
    /// rangé sous macOS) se retrouve tout en bas, sous des dizaines d'apps à 0 %.
    public static func launchers(_ entries: [Entry], by order: EntrySort) -> [Launcher] {
        var totals: [Launcher: Double] = [:]
        for entry in entries {
            totals[entry.launcher, default: 0] += order == .memory ? Double(entry.rssKB) : entry.cpu
        }
        let present = Launcher.allCases.filter { totals[$0] != nil }
        guard order != .name else { return present }
        let rank = Dictionary(uniqueKeysWithValues: Launcher.allCases.enumerated().map { ($1, $0) })
        return present.sorted {
            totals[$0]! != totals[$1]! ? totals[$0]! > totals[$1]! : rank[$0]! < rank[$1]!
        }
    }

    /// Le lanceur qui consomme le plus (CPU en % du Mac, ou mémoire en Ko).
    public static func topConsumer(_ entries: [Entry], byMemory: Bool) -> (Launcher, Double)? {
        var totals: [Launcher: Double] = [:]
        for entry in entries { totals[entry.launcher, default: 0] += byMemory ? Double(entry.rssKB) : entry.cpu }
        return totals.max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }

    // MARK: Serveurs locaux

    /// Tout ce qu'on peut joindre depuis le Mac : serveurs de dev, conteneurs aux ports publiés, puis les apps et
    /// processus qui attendent des connexions sur un port.
    public static func localServers(_ entries: [Entry]) -> [Entry] {
        entries.filter { $0.kind == .server || !$0.ports.isEmpty }
    }

    /// Sections de la vue « Serveurs locaux », dans cet ordre (les vides comprises).
    public static func localServerSections(_ entries: [Entry]) -> [(title: String, kinds: Set<Entry.Kind>)] {
        [("Serveurs de dev", [.server]), ("Conteneurs", [.container]),
         ("Autres ports en écoute", [.app, .process, .port])]
    }

    /// Sous-titre pour la vue « Serveurs locaux » : les ports d'abord, quand le sous-titre habituel ne les montre pas.
    public static func listeningSubtitle(_ entry: Entry) -> String {
        guard !entry.ports.isEmpty, entry.kind != .server, entry.kind != .container else { return entry.subtitle }
        let ports = portsText(entry.ports)
        if entry.subtitle.hasPrefix(ports) { return entry.subtitle }
        return entry.subtitle.isEmpty ? ports : "\(ports) · \(entry.subtitle)"
    }

    /// Ports du Mac publiés par un conteneur (« 0.0.0.0:5432->5432/tcp ») ; pour une plage, son premier port.
    public static func publishedPorts(_ text: String) -> [Int] {
        var ports = Set<Int>()
        for mapping in text.split(separator: ",") {
            guard let arrow = mapping.range(of: "->") else { continue }
            let host = mapping[..<arrow.lowerBound]
            guard let colon = host.lastIndex(of: ":") else { continue }
            let range = host[host.index(after: colon)...]
            if let port = Int(range.split(separator: "-").first ?? "") { ports.insert(port) }
        }
        return ports.sorted()
    }

    // MARK: Fabrication

    static func server(_ listener: Listener, now: Date) -> Entry {
        let launcher = Launcher.classify(origin: listener.origin, verdict: listener.verdict, isApp: false)
        let url = Naming.url(for: listener)
        let title = Naming.listenerTitle(listener, launcher: launcher)
        var parts = [url.map { "localhost:\($0.port ?? 0)" } ?? portsText(listener.ports)]
        parts += context(origin: listener.origin, launcher: launcher, startedAt: listener.startedAt, now: now)
        let what = title.hasPrefix("Tunnel SSH") ? "Tunnel SSH qui relie un port de ce Mac à une autre machine"
            : listener.project.map { "Serveur de dev du dossier \($0)" } ?? "Serveur de dev"
        return Entry(
            id: "srv:\(listener.pid)", kind: .server, launcher: launcher, title: title,
            technicalName: listener.summary ?? listener.name, subtitle: parts.joined(separator: " · "),
            explanation: explanation(what: what, launcher: launcher, origin: listener.origin,
                                     startedAt: listener.startedAt, now: now, verdict: listener.verdict,
                                     stopEffect: "L'arrêter coupe ce serveur ; on peut le relancer à tout moment."),
            cpu: listener.cpu, rssKB: listener.rssKB, ports: listener.ports, url: url, count: 1,
            target: listener.target, verdict: listener.verdict, confirm: false, origin: listener.origin,
            command: listener.command, cwd: listener.cwd, project: listener.project, branch: listener.gitBranch,
            startedAt: listener.startedAt, pids: [listener.pid])
    }

    static func port(_ listener: Listener, now: Date) -> Entry {
        let launcher = Launcher.classify(origin: listener.origin, verdict: listener.verdict,
                                         isApp: Paths.ownerApp(path: listener.path) != nil)
        var parts = [portsText(listener.ports)]
        parts += context(origin: listener.origin, launcher: launcher, startedAt: listener.startedAt, now: now)
        return Entry(
            id: "port:\(listener.pid)", kind: .port, launcher: launcher, title: Naming.portTitle(listener, launcher: launcher),
            technicalName: listener.summary ?? listener.name, subtitle: parts.joined(separator: " · "),
            explanation: explanation(what: "Processus qui attend des connexions sur le port \(portsText(listener.ports))",
                                     launcher: launcher, origin: listener.origin, startedAt: listener.startedAt,
                                     now: now, verdict: listener.verdict,
                                     stopEffect: "L'arrêter peut gêner l'app qui s'en sert."),
            cpu: listener.cpu, rssKB: listener.rssKB, ports: listener.ports, url: nil, count: 1,
            target: listener.target, verdict: listener.verdict, confirm: true, origin: listener.origin,
            command: listener.command, cwd: listener.cwd, project: listener.project, branch: nil,
            startedAt: listener.startedAt, pids: [listener.pid])
    }

    static func app(_ item: TopItem, ports: [Int], now: Date) -> Entry {
        let launcher = Launcher.classify(origin: item.origin, verdict: item.verdict, isApp: true)
        var parts: [String] = []
        if !ports.isEmpty, ports.count <= 2 { parts.append(portsText(ports)) }
        parts.append(item.pids.count > 1 ? "\(item.pids.count) processus" : "app")
        if launcher != .apps, let origin = item.origin, origin.label != "macOS" { parts.append(origin.label) }
        let what = item.name == "claude" ? "Les sessions de Claude Code (\(item.pids.count) processus)"
            : "App \(item.name)" + (item.pids.count > 1 ? " et ses \(item.pids.count - 1) processus d'appoint" : "")
        return Entry(
            id: item.id, kind: .app, launcher: launcher, title: Naming.appTitle(item), technicalName: item.name,
            subtitle: parts.joined(separator: " · "),
            explanation: explanation(what: what, launcher: launcher, origin: item.origin, startedAt: item.startedAt,
                                     now: now, verdict: item.verdict,
                                     stopEffect: "L'arrêter revient à la quitter avec ⌘Q : elle peut demander d'enregistrer."),
            cpu: item.cpu, rssKB: item.rssKB, ports: ports, url: nil, count: item.pids.count, target: item.target,
            verdict: item.verdict, confirm: true, origin: item.origin, command: item.command, cwd: item.cwd,
            project: nil, branch: nil, startedAt: item.startedAt, pids: item.pids)
    }

    static func process(_ item: TopItem, now: Date) -> Entry {
        let launcher = Launcher.classify(origin: item.origin, verdict: item.verdict, isApp: false)
        var parts: [String] = []
        if let folder = shortFolder(item.cwd) { parts.append(folder) }
        parts += context(origin: item.origin, launcher: launcher, startedAt: item.startedAt, now: now)
        if parts.isEmpty { parts.append(item.detail ?? item.name) }
        let script = Naming.script(item)
        let what = script.map(\.title)
            ?? Naming.systemNames[item.name].map { "Processus de macOS (\($0.lowercased()))" }
            ?? "Programme \(item.name)"
        let effect = script != nil
            ? "Il s'arrête seul quand son travail est fini ; l'arrêter interrompt ce travail."
            : "L'arrêter interrompt ce qu'il est en train de faire."
        return Entry(
            id: item.id, kind: .process, launcher: launcher, title: Naming.processTitle(item, launcher: launcher),
            technicalName: [item.name, item.detail].compactMap { $0 }.joined(separator: " "),
            subtitle: parts.joined(separator: " · "),
            explanation: explanation(what: what, launcher: launcher, origin: item.origin, startedAt: item.startedAt,
                                     now: now, verdict: item.verdict, stopEffect: effect),
            cpu: item.cpu, rssKB: item.rssKB, ports: [], url: nil, count: 1, target: item.target,
            verdict: item.verdict, confirm: true, origin: item.origin, command: item.command, cwd: item.cwd,
            project: nil, branch: nil, startedAt: item.startedAt, pids: item.pids)
    }

    /// Réunit les processus autorisés semblables (même lanceur, même programme, même script).
    static func groupedProcesses(_ items: [TopItem], now: Date) -> [Entry] {
        var buckets: [String: [TopItem]] = [:]
        var order: [String] = []
        for item in items {
            let launcher = Launcher.classify(origin: item.origin, verdict: item.verdict, isApp: false)
            let key = item.verdict.isAllowed
                ? "\(launcher.rawValue)|\(item.name)|\(Naming.script(item)?.name ?? item.detail ?? "")"
                : "seul|\(item.id)"
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order.map { key in
            let members = buckets[key]!
            let first = process(members[0], now: now)
            guard members.count > 1 else { return first }
            var entry = first
            let count = members.count
            entry.id = "grp:" + key
            entry.count = count
            entry.cpu = members.reduce(0) { $0 + $1.cpu }
            entry.rssKB = members.reduce(0) { $0 + $1.rssKB }
            entry.pids = members.flatMap(\.pids).sorted()
            entry.target = .group(members.map(\.target))
            if let script = Naming.script(members[0]) {
                entry.title = script.groupTitle(count)
            } else {
                entry.title = "\(entry.title) × \(count)"
            }
            let starts = members.compactMap(\.startedAt)
            var parts: [String] = []
            let folders = Set(members.compactMap { shortFolder($0.cwd) })
            if folders.count == 1, let folder = folders.first { parts.append(folder) }
            else if !folders.isEmpty { parts.append("\(folders.count) dossiers") }
            if let newest = starts.max(), let oldest = starts.min() {
                let young = Durations.short(now.timeIntervalSince(newest)), old = Durations.short(now.timeIntervalSince(oldest))
                parts.append(young == old ? "il y a \(old)" : "de \(young) à \(old)")
            }
            entry.subtitle = parts.isEmpty ? "\(count) processus" : parts.joined(separator: " · ")
            entry.explanation = entry.explanation.replacingOccurrences(of: "Il s'arrête seul", with: "Ils s'arrêtent seuls")
                .replacingOccurrences(of: "l'arrêter interrompt", with: "« Tout arrêter » interrompt")
                .replacingOccurrences(of: "L'arrêter interrompt", with: "« Tout arrêter » interrompt")
            entry.explanation = "\(count) processus identiques. " + entry.explanation
            return entry
        }
    }

    static func container(_ container: Container) -> Entry {
        Entry(
            id: "ctr:\(container.id)", kind: .container, launcher: .docker, title: container.name,
            technicalName: container.image,
            subtitle: [container.image, container.ports].filter { !$0.isEmpty }.joined(separator: " · "),
            explanation: "Conteneur Docker (image \(container.image), \(container.status)). L'arrêter fait un « docker stop » ; on peut le relancer depuis Docker.",
            cpu: 0, rssKB: 0, ports: publishedPorts(container.ports), url: nil, count: 1,
            target: .container(id: container.id), verdict: .allowed,
            confirm: false, origin: nil, command: container.image, cwd: nil, project: nil, branch: nil, startedAt: nil,
            pids: [])
    }

    // MARK: Textes

    static func portsText(_ ports: [Int]) -> String {
        ports.map { ":\($0)" }.joined(separator: " ")
    }

    /// Lanceur précis quand la section ne le dit pas (« Terminal »), puis l'ancienneté.
    static func context(origin: ProcessOrigin?, launcher: Launcher, startedAt: Date?, now: Date) -> [String] {
        var parts: [String] = []
        if launcher == .you, let origin { parts.append(origin.label) }
        if let startedAt { parts.append("il y a \(Durations.short(now.timeIntervalSince(startedAt)))") }
        return parts
    }

    /// Dossier court : relatif au projet, sinon le dernier élément du chemin (`/tmp/run-3` → `run-3`).
    static func shortFolder(_ cwd: String?) -> String? {
        guard let cwd, cwd != "/" else { return nil }
        let home = NSHomeDirectory()
        if let project = Paths.project(cwd: cwd, home: home), !project.hasPrefix("/") { return project }
        return Paths.basename(cwd)
    }

    static func explanation(what: String, launcher: Launcher, origin: ProcessOrigin?, startedAt: Date?, now: Date,
                            verdict: Verdict, stopEffect: String) -> String {
        let age = startedAt.map { " il y a \(Durations.short(now.timeIntervalSince($0)))" } ?? ""
        var who: String
        switch launcher {
        case .claude, .codex:
            // Lancé par l'app elle-même (Claude Code ouvert depuis l'app) ou par une session d'agent.
            who = origin?.kind == .app ? "lancé par l'app \(origin!.label)\(age)."
                : "lancé par une session \(launcher.label)\(age)."
        case .orphan:
            who = "lancé\(age) par une session aujourd'hui fermée. Personne ne semble s'en servir, mais vérifie avant de l'arrêter."
        case .you: who = "lancé depuis \(origin?.label ?? "un terminal")\(age)."
        case .docker: who = "géré par Docker."
        case .apps: who = origin.map { $0.label == "macOS" ? "ouvert normalement\(age)." : "lancé par \($0.label)\(age)." }
            ?? "ouvert\(age)."
        case .macos:
            who = origin?.kind == .service ? "service lancé automatiquement par macOS (launchd), qui peut redémarrer seul."
                : "fait partie de macOS."
        }
        var text = "\(what), \(who)"
        if case let .locked(reason) = verdict {
            text += " Protégé, \(reason) : MenuBar Monitor ne propose pas de l'arrêter."
        } else {
            text += " " + stopEffect
        }
        return text
    }
}
