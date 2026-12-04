import AppKit
import Darwin
import Foundation

public enum StopResult: Equatable, Sendable {
    case stopped
    case stillRunning
    case refused(String)
    case failed(String)
}

/// Arrêt propre (SIGTERM, ⌘Q pour une app, `docker stop`), puis forcé sur demande seulement.
public enum Stopper {
    /// Bloquant jusqu'à `wait` secondes : à appeler hors du fil principal.
    public static func stop(_ target: StopTarget, wait: TimeInterval = 5) -> StopResult {
        switch target {
        case let .process(pid, path):
            if let refusal = check(pid: pid, expectedPath: path) { return .refused(refusal) }
            guard kill(pid, SIGTERM) == 0 else { return .failed(String(cString: strerror(errno))) }
            return waitGone(pid, timeout: wait) ? .stopped : .stillRunning

        case let .app(pid, bundle):
            let path = Paths.executablePath(pid)
            guard Paths.appBundle(of: path) == bundle else { return .refused("Le processus a changé") }
            if let refusal = check(pid: pid, expectedPath: path) { return .refused(refusal) }
            let asked = onMain { NSRunningApplication(processIdentifier: pid)?.terminate() ?? false }
            if !asked { guard kill(pid, SIGTERM) == 0 else { return .failed(String(cString: strerror(errno))) } }
            return waitGone(pid, timeout: wait) ? .stopped : .stillRunning

        case let .container(id):
            guard let docker = Collector.findDocker() else { return .failed("Docker introuvable") }
            // `docker stop` envoie SIGTERM, puis force lui-même après 10 s.
            guard let result = Shell.run(docker, ["stop", id], timeout: 30) else { return .failed("Docker ne répond pas") }
            return result.status == 0 ? .stopped : .failed(result.out.trimmingCharacters(in: .whitespacesAndNewlines))

        case let .group(targets):
            return stopGroup(targets, wait: wait)
        }
    }

    /// SIGTERM à tous d'un coup, puis une seule attente. Un membre déjà disparu compte comme arrêté.
    static func stopGroup(_ targets: [StopTarget], wait: TimeInterval) -> StopResult {
        var pending: [Int32] = [], refusals: [String] = [], stillRunning = false
        for target in targets {
            guard case let .process(pid, path) = target else {
                switch stop(target, wait: wait) {
                case .stopped: break
                case .stillRunning: stillRunning = true
                case let .refused(message), let .failed(message): refusals.append(message)
                }
                continue
            }
            if let refusal = check(pid: pid, expectedPath: path) {
                if refusal != "Le processus n'existe plus" { refusals.append(refusal) }
                continue
            }
            if kill(pid, SIGTERM) == 0 { pending.append(pid) } else { refusals.append(String(cString: strerror(errno))) }
        }
        let deadline = Date().addingTimeInterval(wait)
        while pending.contains(where: { !isGone($0) }), Date() < deadline { usleep(100_000) }
        if stillRunning || pending.contains(where: { !isGone($0) }) { return .stillRunning }
        guard let first = refusals.first else { return .stopped }
        return pending.isEmpty && refusals.count == targets.count ? .refused(first)
            : .failed("\(refusals.count) sur \(targets.count) non arrêtés : \(first)")
    }

    /// SIGKILL, seulement après une demande explicite.
    public static func force(pid: Int32, path: String) -> StopResult {
        if let refusal = check(pid: pid, expectedPath: path) { return .refused(refusal) }
        guard kill(pid, SIGKILL) == 0 else { return .failed(String(cString: strerror(errno))) }
        return waitGone(pid, timeout: 2) ? .stopped : .stillRunning
    }

    /// Revérifie juste avant le signal : même exécutable qu'à l'affichage (pas de PID réutilisé) et toujours non protégé.
    static func check(pid: Int32, expectedPath: String) -> String? {
        if pid <= 1 { return "Processus du système" }
        guard let info = Paths.bsdInfo(pid) else {
            // Illisible mais vivant : il appartient à root ou à un autre utilisateur.
            return isGone(pid) ? "Le processus n'existe plus" : "Processus root ou d'un autre utilisateur"
        }
        if info.zombie { return "Le processus n'existe plus" }
        let path = Paths.executablePath(pid)
        guard path == expectedPath else { return "Le processus a changé" }
        let args = Shell.run("/bin/ps", ["-o", "args=", "-p", String(pid)], timeout: 2)?.out
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if case let .locked(reason) = Protection.verdict(path: path, args: args, pid: pid, uid: info.uid,
                                                         ownPID: getpid(), ownUID: getuid()) {
            return reason
        }
        return nil
    }

    static func waitGone(_ pid: Int32, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if isGone(pid) { return true }
            usleep(100_000)
        } while Date() < deadline
        return isGone(pid)
    }

    public static func isGone(_ pid: Int32) -> Bool {
        if let info = Paths.bsdInfo(pid) { return info.zombie }
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    private static func onMain<T>(_ work: () -> T) -> T {
        Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }
}
