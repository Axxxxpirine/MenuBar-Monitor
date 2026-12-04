import Foundation

/// Noms lisibles : « Site Atelier » plutôt que « vite », « Script Python replay.py » plutôt que « pypy3 ».
public enum Naming {
    /// Outils dont le serveur se consulte dans le navigateur.
    static let webTools: Set<String> = [
        "vite", "next", "next-server", "astro", "nuxt", "nuxi", "webpack", "webpack-dev-server", "parcel", "remix",
        "svelte-kit", "gatsby", "http.server", "serve", "live-server", "browser-sync", "eleventy", "hugo", "jekyll",
        "storybook", "expo", "react-scripts", "wrangler", "vercel", "netlify", "http-server", "sirv", "vitepress",
        "docusaurus", "ng", "vue-cli-service", "rsbuild", "rspack", "angular", "streamlit", "flask", "uvicorn",
    ]

    static let databases = [
        "postgres": "Base PostgreSQL", "redis-server": "Redis", "mongod": "MongoDB", "mysqld": "MySQL",
    ]

    /// Processus du système aux noms obscurs.
    static let systemNames = [
        "WindowServer": "Affichage de macOS", "kernel_task": "Noyau de macOS", "launchd": "Démarrage de macOS",
        "mds": "Indexation Spotlight", "mds_stores": "Indexation Spotlight", "mdworker": "Indexation Spotlight",
        "mdworker_shared": "Indexation Spotlight", "corespotlightd": "Indexation Spotlight",
        "backupd": "Time Machine", "photoanalysisd": "Analyse des photos", "mediaanalysisd": "Analyse des photos",
        "softwareupdated": "Mises à jour de macOS", "bird": "iCloud Drive", "cloudd": "iCloud",
        "coreaudiod": "Son de macOS", "fileproviderd": "Fichiers iCloud", "logd": "Journal de macOS",
        "trustd": "Certificats de macOS", "nsurlsessiond": "Téléchargements de macOS", "Finder": "Finder",
        "Dock": "Dock", "loginwindow": "Session de macOS", "syspolicyd": "Sécurité de macOS",
    ]

    /// Langage d'un interpréteur, ou `nil`.
    static func language(of executable: String) -> String? {
        let name = executable.lowercased()
        if Paths.isPython(name) { return "Python" }
        switch name {
        case "node": return "Node"
        case "bun": return "Bun"
        case "deno": return "Deno"
        case "ruby": return "Ruby"
        case "php": return "PHP"
        default: return nil
        }
    }

    /// Vrai si la commande lance un outil web connu (`…/.bin/vite`, `astro.mjs`, `-m http.server`).
    /// Seuls comptent les chemins de scripts, le module après `-m` et le premier mot du résumé : un simple argument
    /// (« appmarket serve ») ne fait pas un site.
    static func isWebServer(command: String, summary: String?) -> Bool {
        let tokens = command.split(separator: " ").map(String.init)
        var words: [String] = []
        for (index, token) in tokens.enumerated() {
            if token.contains("/") { words.append(tool(token)) }
            if token == "-m", index + 1 < tokens.count { words.append(tool(tokens[index + 1])) }
        }
        if let summary { words.append(tool(String(summary.split(separator: " ").first ?? ""))) }
        return words.contains { webTools.contains($0) }
    }

    /// `/x/node_modules/astro/bin/astro.mjs` → `astro`.
    private static func tool(_ token: String) -> String {
        var name = Paths.basename(token).lowercased()
        for suffix in [".mjs", ".cjs", ".js", ".ts", ".py"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name
    }

    /// Destination d'un `ssh` (sans l'utilisateur) : `alex@203.0.113.5` → `203.0.113.5`.
    static func sshHost(_ command: String) -> String? {
        let withValue: Set<String> = ["-o", "-L", "-R", "-D", "-p", "-i", "-l", "-F", "-J", "-W", "-b", "-c", "-e",
                                      "-m", "-O", "-Q", "-S", "-w", "-E", "-B", "-I"]
        var tokens = command.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return nil }
        tokens.removeFirst()
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if withValue.contains(token) { index += 2; continue }
            if token.hasPrefix("-") { index += 1; continue }
            return token.split(separator: "@").last.map(String.init)
        }
        return nil
    }

    /// Titre d'un processus en écoute : site, serveur, base de données ou tunnel.
    static func listenerTitle(_ listener: Listener, launcher: Launcher) -> String {
        let exe = Paths.basename(listener.path.isEmpty ? listener.name : listener.path)
        if exe == "ssh", let host = sshHost(listener.command) { return "Tunnel SSH vers \(host)" }
        let base = listener.repoName ?? listener.project.map { String($0.split(separator: "/").first ?? "") }
        if let database = databases[exe] { return base.map { "\(database) \($0)" } ?? database }
        let kind = isWebServer(command: listener.command, summary: listener.summary) ? "Site" : "Serveur"
        guard let base, !base.isEmpty, !base.hasPrefix(".") else { return "\(kind) \(listener.summary ?? listener.name)" }
        guard listener.isWorktree else { return "\(kind) \(base)" }
        let copy = launcher == .claude || launcher == .codex ? "copie \(launcher.label)" : "worktree"
        return "\(kind) \(base), \(copy)"
    }

    /// Adresse à ouvrir dans le navigateur : serveurs de dev web ou applicatifs, pas les tunnels ni les bases.
    static func url(for listener: Listener) -> URL? {
        let exe = Paths.basename(listener.path.isEmpty ? listener.name : listener.path)
        guard listener.isDev, exe != "ssh", databases[exe] == nil, let port = listener.ports.first else { return nil }
        return URL(string: "http://localhost:\(port)")
    }

    /// Script lancé par un interpréteur : « Script Python replay.py », ou « Serveur MCP rea-agents ».
    struct Script: Equatable {
        let language: String
        let name: String
        let isMCP: Bool

        var title: String { isMCP ? "Serveur MCP \(name)" : "Script \(language) \(name)" }

        func groupTitle(_ count: Int) -> String {
            isMCP ? "\(count) serveurs MCP \(name)" : "\(count) scripts \(language) \(name)"
        }
    }

    static func script(_ item: TopItem) -> Script? {
        guard !item.isApp, let language = language(of: item.name), let detail = item.detail else { return nil }
        let tokens = detail.split(separator: " ").map(String.init)
        guard var name = tokens.first else { return nil }
        // `npm exec paquet@1.2.3` ou `npx paquet` : le paquet, sans sa version.
        if name == "exec" || name == "npx" || name == "x", tokens.count > 1 {
            name = tokens[1]
            if let at = name.lastIndex(of: "@"), at != name.startIndex { name = String(name[..<at]) }
        }
        let words = item.command.lowercased().split(separator: " ")
        let isMCP = words.contains("mcp") || name.lowercased().contains("mcp")
        return Script(language: language, name: name, isMCP: isMCP)
    }

    /// Titre d'un processus seul : nom du système traduit, script, sinon le nom suivi de l'app qui l'a lancé.
    static func processTitle(_ item: TopItem, launcher: Launcher) -> String {
        if let friendly = systemNames[item.name] { return friendly }
        if let script = script(item) { return script.title }
        return withApp(item.name, origin: item.origin, launcher: launcher)
    }

    /// Titre d'un port qui n'est pas un serveur de dev (souvent un assistant d'app).
    static func portTitle(_ listener: Listener, launcher: Launcher) -> String {
        let exe = Paths.basename(listener.path.isEmpty ? listener.name : listener.path)
        if let language = language(of: exe), let summary = listener.summary { return "Serveur \(language) \(summary)" }
        return withApp(listener.name, origin: listener.origin, launcher: launcher)
    }

    /// « node (Elgato Stream Deck) » : un nom générique gagne l'app qui l'a lancé.
    static func withApp(_ name: String, origin: ProcessOrigin?, launcher: Launcher) -> String {
        guard launcher == .apps, let origin, origin.kind == .app, origin.label != "macOS", origin.label != name else {
            return name
        }
        return "\(name) (\(origin.label))"
    }

    static func appTitle(_ item: TopItem) -> String {
        item.name == "claude" ? "Sessions Claude Code" : item.name
    }
}
