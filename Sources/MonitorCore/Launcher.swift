import Foundation

/// Qui a lancé ce qui tourne : la clé de rangement du panneau et de la fenêtre, dans cet ordre.
public enum Launcher: String, Codable, CaseIterable, Sendable, Identifiable {
    case claude, codex, orphan, you, docker, apps, macos

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .orphan: return "Plus de session"
        case .you: return "Toi"
        case .docker: return "Docker"
        case .apps: return "Apps"
        case .macos: return "macOS"
        }
    }

    /// Lanceurs détaillés ligne par ligne dans le panneau ; les autres y tiennent sur une ligne de résumé.
    public var isDetailedInPanel: Bool {
        switch self {
        case .claude, .codex, .orphan, .you: return true
        case .docker, .apps, .macos: return false
        }
    }

    /// Apps depuis lesquelles c'est toi qui lance les commandes (terminaux et éditeurs).
    static let userApps: Set<String> = [
        "Terminal", "iTerm", "VS Code", "Cursor", "Xcode", "Warp", "Ghostty", "Zed", "WezTerm", "Alacritty", "kitty",
        "Nova", "Sublime Text", "IntelliJ IDEA", "PyCharm", "WebStorm", "Android Studio", "Windsurf", "Fleet",
    ]

    /// Protections qui désignent le système, root ou un autre compte : rangés sous macOS quelle que soit l'origine.
    static let systemReasons: Set<String> = [
        "Processus du système", "Processus root", "Autre utilisateur", "Exécutable inconnu", "Processus critique",
    ]

    public static func classify(origin: ProcessOrigin?, verdict: Verdict, isApp: Bool) -> Launcher {
        if case let .locked(reason) = verdict, systemReasons.contains(reason) { return .macos }
        guard let origin else { return isApp ? .apps : .macos }
        switch origin.kind {
        case .agent: return origin.label == "Codex" ? .codex : .claude
        case .orphan: return .orphan
        case .service: return .macos
        case .process: return .you
        case .app:
            if origin.label == "Claude" { return .claude }
            if origin.label == "Codex" { return .codex }
            return userApps.contains(origin.label) ? .you : .apps
        }
    }
}
