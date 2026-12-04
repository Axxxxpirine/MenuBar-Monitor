import Darwin
import Foundation

/// D'où vient un processus : l'app ou l'agent qui l'a lancé, trouvé en remontant la chaîne des parents.
public struct ProcessOrigin: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Lancé par une session Claude ou Codex.
        case agent
        /// Lancé depuis une app (Terminal, iTerm, VS Code, Cursor, Xcode…).
        case app
        /// Géré par launchd (LaunchAgent, `brew services`…).
        case service
        /// Parent disparu : rattaché à launchd sans être un service. Ce n'est pas un signal d'arrêt.
        case orphan
        /// Aucune app dans la chaîne (tmux, ssh…) : le plus haut ancêtre est indiqué.
        case process
    }

    public var label: String
    public var kind: Kind
    /// Parents, du plus proche au plus lointain (commande abrégée).
    public var chain: [String]
}

public enum Origin {
    /// Noms d'apps plus courts que le nom du bundle.
    static let appNames = ["Visual Studio Code": "VS Code", "iTerm2": "iTerm", "claude": "Claude"]

    /// `rows` : tous les processus (avec `path`). `launchdJobs` : PID des services launchd de l'utilisateur.
    public static func resolve(pid: Int32, rows: [Int32: ProcRow], launchdJobs: Set<Int32>) -> ProcessOrigin {
        guard let row = rows[pid] else { return ProcessOrigin(label: "inconnu", kind: .process, chain: []) }
        if row.ppid <= 1 {
            // Une app (ou son assistant) rattachée à launchd a été ouverte normalement par macOS : ni orpheline, ni service.
            if Paths.ownerApp(path: row.path) != nil { return ProcessOrigin(label: "macOS", kind: .app, chain: ["launchd"]) }
            if launchdJobs.contains(pid) { return ProcessOrigin(label: "service launchd", kind: .service, chain: ["launchd"]) }
            return ProcessOrigin(label: "orphelin", kind: .orphan, chain: ["launchd (parent disparu)"])
        }

        var ancestors: [ProcRow] = []
        var current = row.ppid
        var seen: Set<Int32> = [pid]
        while current > 1, ancestors.count < 30, !seen.contains(current), let parent = rows[current] {
            ancestors.append(parent)
            seen.insert(current)
            current = parent.ppid
        }
        let chain = ancestors.map(shortCommand)

        // Un agent dans la chaîne l'emporte : c'est lui qui a lancé la commande, quelle que soit l'app qui l'héberge.
        for ancestor in ancestors {
            let name = Paths.basename(ancestor.path).lowercased()
            if name == "claude" { return ProcessOrigin(label: "Claude", kind: .agent, chain: chain) }
            if name == "codex" { return ProcessOrigin(label: "Codex", kind: .agent, chain: chain) }
        }
        // Sinon, l'app la plus haute dans la chaîne (Terminal plutôt que le shell, VS Code plutôt que son assistant).
        if let top = ancestors.last(where: { Paths.ownerApp(path: $0.path) != nil }),
           let bundle = Paths.ownerApp(path: top.path) {
            let name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            return ProcessOrigin(label: appNames[name] ?? name, kind: .app, chain: chain)
        }
        let top = ancestors.last.map { Paths.displayName(path: $0.path, args: $0.args) } ?? "?"
        return ProcessOrigin(label: top, kind: .process, chain: chain)
    }

    /// Commande abrégée : noms de fichier au lieu des chemins complets, 70 caractères au plus.
    static func shortCommand(_ row: ProcRow) -> String {
        if let bundle = Paths.ownerApp(path: row.path), row.path.hasPrefix(bundle + "/Contents/MacOS/") {
            // Exécutable principal d'une app : son nom suffit.
            return Paths.displayName(path: row.path, args: row.args)
        }
        // L'exécutable peut contenir des espaces (« Codex (Aperitif).app/… ») : le remplacer d'un bloc par son nom.
        var args = row.args
        var parts: [String] = []
        if !row.path.isEmpty, args.hasPrefix(row.path) {
            parts.append(Paths.basename(row.path))
            args = String(args.dropFirst(row.path.count))
        }
        var tokens = args.split(separator: " ").map(String.init)
        if parts.isEmpty {
            guard !tokens.isEmpty else { return Paths.displayName(path: row.path, args: row.args) }
            parts.append(Paths.basename(tokens.removeFirst()))
        }
        for token in tokens {
            parts.append(token.hasPrefix("/") ? Paths.basename(token) : token)
        }
        let text = parts.joined(separator: " ")
        return text.count > 70 ? String(text.prefix(69)) + "…" : text
    }

    /// PID des services launchd de l'utilisateur (`launchctl list`).
    public static func launchdJobs() -> Set<Int32> {
        guard let output = Shell.run("/bin/launchctl", ["list"], timeout: 3)?.out else { return [] }
        return Set(output.split(separator: "\n").compactMap { line in
            Int32(line.split(separator: "\t").first ?? "")
        })
    }
}

public enum Durations {
    /// « 40 s », « 9 min », « 1 h 45 », « 2 j 7 h ».
    public static func short(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total) s" }
        if total < 3600 { return "\(total / 60) min" }
        if total < 86400 {
            let minutes = (total % 3600) / 60
            return minutes == 0 ? "\(total / 3600) h" : "\(total / 3600) h \(String(format: "%02d", minutes))"
        }
        let hours = (total % 86400) / 3600
        return hours == 0 ? "\(total / 86400) j" : "\(total / 86400) j \(hours) h"
    }
}

public enum Git {
    /// Nom du dépôt qui contient `directory` et s'il s'agit d'un worktree (nom du dépôt principal dans ce cas).
    public static func repo(forDirectory directory: String) -> (name: String, isWorktree: Bool)? {
        var url = URL(fileURLWithPath: directory)
        let fileManager = FileManager.default
        for _ in 0..<40 {
            let dotGit = url.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return (url.lastPathComponent, false) }
                guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
                      let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
                let gitDir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                guard let range = gitDir.range(of: "/.git/worktrees/") else { return (url.lastPathComponent, false) }
                return ((String(gitDir[..<range.lowerBound]) as NSString).lastPathComponent, true)
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { return nil }
            url = parent
        }
        return nil
    }

    /// Branche du dépôt qui contient `directory` (dossier `.git` ou fichier `.git` de worktree), sans lancer git.
    public static func branch(forDirectory directory: String) -> String? {
        var url = URL(fileURLWithPath: directory)
        let fileManager = FileManager.default
        for _ in 0..<40 {
            let dotGit = url.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
                var gitDir = dotGit
                if !isDirectory.boolValue {
                    // Worktree : « gitdir: <chemin> ».
                    guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
                          let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
                    let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                    gitDir = URL(fileURLWithPath: path, relativeTo: url).standardizedFileURL
                }
                guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
                let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst("ref: refs/heads/".count)) }
                return trimmed.isEmpty ? nil : "détachée (\(trimmed.prefix(7)))"
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { return nil }
            url = parent
        }
        return nil
    }
}
