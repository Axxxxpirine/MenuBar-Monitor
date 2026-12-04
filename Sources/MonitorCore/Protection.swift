import Foundation

/// Ce que l'app ne propose jamais d'arrêter.
public enum Protection {
    static let systemPrefixes = ["/System/Library/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/",
                                 "/System/iOSSupport/", "/System/Volumes/"]
    static let criticalNames: Set<String> = [
        "WindowServer", "kernel_task", "launchd", "loginwindow", "Finder", "Dock", "SystemUIServer", "ControlCenter",
        "NotificationCenter", "coreaudiod", "Spotlight", "mds", "mds_stores", "cfprefsd", "distnoted", "trustd",
        "secd", "universalaccessd", "TextInputMenuAgent", "WallpaperAgent", "talagent", "sharingd", "usernoted",
        "AirPlayUIAgent", "corespotlightd", "lsd", "UserEventAgent", "tccd", "opendirectoryd", "powerd",
    ]
    static let agentBundles = ["/Claude.app/", "/Codex.app/", "/ChatGPT.app/"]
    static let agentNames: Set<String> = ["claude", "codex"]
    static let agentArgs = ["@anthropic-ai/claude-code", "@openai/codex"]

    public static func verdict(path: String, args: String, pid: Int32, uid: UInt32, ownPID: Int32, ownUID: UInt32) -> Verdict {
        if pid <= 1 { return .locked("Processus du système") }
        if pid == ownPID { return .locked("Cette app") }
        if uid != ownUID { return .locked(uid == 0 ? "Processus root" : "Autre utilisateur") }
        if path.isEmpty { return .locked("Exécutable inconnu") }
        if systemPrefixes.contains(where: path.hasPrefix) { return .locked("Processus du système") }
        let name = (path as NSString).lastPathComponent
        if criticalNames.contains(name) { return .locked("Processus critique") }
        if agentBundles.contains(where: path.contains) || agentNames.contains(name.lowercased())
            || agentArgs.contains(where: args.contains) {
            return .locked("Agent IA (Claude ou Codex)")
        }
        return .allowed
    }
}
