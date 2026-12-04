import Darwin
import Foundation

public enum Paths {
    /// Environnements d'exécution typiques d'un serveur de dev.
    static let runtimes: Set<String> = [
        "node", "bun", "deno", "ruby", "php", "java", "go", "uvicorn", "gunicorn", "hypercorn",
        "postgres", "redis-server", "mongod", "mysqld", "rails", "puma", "dotnet", "beam.smp", "elixir",
    ]

    public static func isRuntime(_ name: String) -> Bool {
        let lower = name.lowercased()
        return runtimes.contains(lower) || isPython(lower)
    }

    /// `python`, `python3`, `python3.12`, mais aussi `Python` (le binaire de Python.app qu'utilise le python du système).
    static func isPython(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "python" || lower.hasPrefix("python3") || lower.hasPrefix("python2") || lower.hasPrefix("pypy")
    }

    /// Interpréteurs dont la ligne de commande nomme un script ou un module.
    static let interpreters: Set<String> = ["node", "bun", "deno", "ruby", "php"]

    static func isInterpreter(_ name: String) -> Bool {
        interpreters.contains(name.lowercased()) || isPython(name)
    }

    static func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    /// Le `.app` le plus extérieur qui contient `path`, ou `nil`.
    public static func appBundle(of path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// Le bundle à traiter comme une app à fenêtres. Le binaire de Python.app (python du système) n'en est pas une.
    static func ownerApp(path: String) -> String? {
        guard let bundle = appBundle(of: path), !isPython(basename(path)) else { return nil }
        return bundle
    }

    /// Serveur de dev : hors app à fenêtres (ou environnement d'exécution connu), et ni l'exécutable ni le dossier
    /// courant dans `~/Library` (plugins et assistants d'apps, comme ceux de Stream Deck).
    public static func looksLikeDevServer(name: String, path: String, cwd: String?, home: String) -> Bool {
        let library = home + "/Library/"
        if path.hasPrefix(library) || (cwd?.hasPrefix(library) ?? false) { return false }
        return isRuntime(name) || ownerApp(path: path) == nil
    }

    /// Nom à afficher : celui de l'exécutable, ou pour un interpréteur le nom sous lequel il a été lancé (`python3`).
    public static func displayName(path: String, args: String) -> String {
        let first = basename(String(args.split(separator: " ").first ?? ""))
        guard !path.isEmpty else { return first.isEmpty ? "?" : first }
        let exe = basename(path)
        if isPython(exe), isPython(first) { return first }
        return exe
    }

    /// Résumé lisible d'une commande : pour un interpréteur, le script ou le module (`vite`, `http.server 8765`),
    /// suivi d'un éventuel mot qui n'est ni une option ni un chemin ; sinon le nom de l'exécutable.
    public static func summary(args: String, executable: String) -> String {
        let exe = basename(executable)
        let tokens = args.split(separator: " ").map(String.init)
        guard isInterpreter(exe) || isInterpreter(basename(tokens.first ?? "")), tokens.count > 1 else { return exe }
        var index = 1
        var main: String?
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            if token == "-m", index < tokens.count {
                main = tokens[index]
                index += 1
                break
            }
            if token.hasPrefix("-") { continue }
            main = basename(token)
            break
        }
        guard var result = main else { return exe }
        if index < tokens.count, !tokens[index].hasPrefix("-"), !tokens[index].contains("/") {
            result += " " + tokens[index]
        }
        return result
    }

    /// Dossier lisible d'un processus : chemin relatif à `~/Documents/DEV` (le projet), sinon relatif au dossier
    /// personnel, sinon le chemin complet ; `nil` pour la racine (apps lancées depuis le Finder).
    public static func project(cwd: String, home: String) -> String? {
        if cwd.isEmpty || cwd == "/" { return nil }
        let dev = home + "/Documents/DEV/"
        if cwd.hasPrefix(dev) { return String(cwd.dropFirst(dev.count)) }
        if cwd == home { return "~" }
        if cwd.hasPrefix(home + "/") { return String(cwd.dropFirst(home.count + 1)) }
        return cwd
    }

    // MARK: Informations du noyau

    public static func executablePath(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return String(cString: buffer)
    }

    public static func cwd(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    /// Propriétaire et état (zombie ou non) d'un processus ; `nil` s'il n'existe plus.
    public static func bsdInfo(_ pid: Int32) -> (uid: UInt32, zombie: Bool)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return (info.pbi_uid, info.pbi_status == UInt32(SZOMB))
    }

    /// Heure de démarrage d'un processus de l'utilisateur.
    public static func startDate(_ pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }
}
