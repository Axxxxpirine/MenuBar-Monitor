import XCTest
@testable import MonitorCore

final class EntriesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func origin(_ label: String, _ kind: ProcessOrigin.Kind, _ chain: [String] = []) -> ProcessOrigin {
        ProcessOrigin(label: label, kind: kind, chain: chain)
    }

    private func listener(pid: Int32, port: Int, name: String = "node", summary: String? = "vite",
                          command: String = "node /x/node_modules/.bin/vite --port 5173",
                          cwd: String? = "/Users/alex/Documents/DEV/Atelier", project: String? = "Atelier",
                          repoName: String? = "Atelier", isWorktree: Bool = false,
                          origin: ProcessOrigin? = nil, isDev: Bool = true, path: String = "/opt/homebrew/bin/node") -> Listener {
        Listener(pid: pid, name: name, summary: summary, ports: [port], cwd: cwd, project: project, path: path,
                 verdict: .allowed, isDev: isDev, cpu: 0.2, rssKB: 80_000, command: command,
                 startedAt: now.addingTimeInterval(-1500), origin: origin ?? self.origin("Claude", .agent),
                 gitBranch: "main", repoName: repoName, isWorktree: isWorktree)
    }

    private func process(pid: Int32, name: String, detail: String?, cpu: Double, rssKB: Int = 400_000,
                         command: String, origin: ProcessOrigin?, verdict: Verdict = .allowed, cwd: String? = nil) -> TopItem {
        TopItem(id: "pid:\(pid)", name: name, detail: detail, cpu: cpu, rssKB: rssKB, pids: [pid],
                target: .process(pid: pid, path: "/bin/\(name)"), verdict: verdict, isApp: false,
                origin: origin, command: command, cwd: cwd, startedAt: now.addingTimeInterval(-600))
    }

    private func app(_ name: String, pids: [Int32], cpu: Double = 1, rssKB: Int = 2_000_000) -> TopItem {
        let bundle = "/Applications/\(name).app"
        return TopItem(id: bundle, name: name, detail: "\(pids.count) processus", cpu: cpu, rssKB: rssKB, pids: pids,
                       target: .app(pid: pids[0], bundle: bundle), verdict: .allowed, isApp: true,
                       origin: origin("macOS", .app), command: bundle, cwd: nil, startedAt: nil)
    }

    private func snapshot(servers: [Listener] = [], others: [Listener] = [], top: [TopItem] = [],
                          docker: DockerState = .stopped) -> Snapshot {
        Snapshot(load: SystemLoad(cpu: 0.4, memUsed: 0.6, pressure: .normal), servers: servers, otherListeners: others,
                 docker: docker, top: top, date: now)
    }

    // MARK: Lanceurs

    func testClassify() {
        XCTAssertEqual(Launcher.classify(origin: origin("Claude", .agent), verdict: .allowed, isApp: false), .claude)
        XCTAssertEqual(Launcher.classify(origin: origin("Codex", .agent), verdict: .allowed, isApp: false), .codex)
        XCTAssertEqual(Launcher.classify(origin: origin("Claude", .app), verdict: .allowed, isApp: false), .claude)
        XCTAssertEqual(Launcher.classify(origin: origin("Terminal", .app), verdict: .allowed, isApp: false), .you)
        XCTAssertEqual(Launcher.classify(origin: origin("VS Code", .app), verdict: .allowed, isApp: false), .you)
        XCTAssertEqual(Launcher.classify(origin: origin("tmux", .process), verdict: .allowed, isApp: false), .you)
        XCTAssertEqual(Launcher.classify(origin: origin("service launchd", .service), verdict: .allowed, isApp: false), .macos)
        XCTAssertEqual(Launcher.classify(origin: origin("orphelin", .orphan), verdict: .allowed, isApp: false), .orphan)
        XCTAssertEqual(Launcher.classify(origin: origin("Archicad", .app), verdict: .allowed, isApp: false), .apps)
        XCTAssertEqual(Launcher.classify(origin: origin("macOS", .app), verdict: .allowed, isApp: true), .apps)
        XCTAssertEqual(Launcher.classify(origin: origin("Claude", .agent), verdict: .locked("Processus root"), isApp: false), .macos)
        XCTAssertEqual(Launcher.classify(origin: nil, verdict: .locked("Processus du système"), isApp: false), .macos)
        XCTAssertEqual(Launcher.classify(origin: nil, verdict: .allowed, isApp: true), .apps)
        // Un agent protégé reste chez son lanceur : seuls root, le système et les autres utilisateurs vont à macOS.
        XCTAssertEqual(Launcher.classify(origin: origin("Codex", .agent), verdict: .locked("Agent IA (Claude ou Codex)"), isApp: false), .codex)
    }

    // MARK: Noms

    func testSiteTitle() {
        let entries = Entries.build(snapshot(servers: [listener(pid: 10, port: 5173)]))
        XCTAssertEqual(entries.count, 1)
        let site = entries[0]
        XCTAssertEqual(site.title, "Site Atelier")
        XCTAssertEqual(site.kind, .server)
        XCTAssertEqual(site.launcher, .claude)
        XCTAssertEqual(site.url, URL(string: "http://localhost:5173"))
        XCTAssertFalse(site.confirm)
        XCTAssertEqual(site.technicalName, "vite")
    }

    func testServerTitleWhenNotWebTool() {
        let server = listener(pid: 11, port: 8798, name: "Python", summary: "appmarket serve",
                              command: "/x/Python -m appmarket serve --port 8798",
                              cwd: "/Users/alex/Documents/DEV/Boutique", project: "Boutique", repoName: "Boutique")
        XCTAssertEqual(Entries.build(snapshot(servers: [server]))[0].title, "Serveur Boutique")
    }

    func testWorktreeTitle() {
        let server = listener(pid: 12, port: 5197, cwd: "/Users/alex/.codex/worktrees/atelier-machines",
                              project: ".codex/worktrees/atelier-machines", repoName: "Atelier", isWorktree: true,
                              origin: origin("Codex", .agent))
        let entry = Entries.build(snapshot(servers: [server]))[0]
        XCTAssertEqual(entry.title, "Site Atelier, copie Codex")
        XCTAssertEqual(entry.launcher, .codex)
    }

    func testSSHTunnelTitle() {
        let tunnel = listener(pid: 13, port: 8765, name: "ssh", summary: nil,
                              command: "/usr/bin/ssh -NT -o BatchMode=yes -L 127.0.0.1:8765:127.0.0.1:8765 alex@203.0.113.5",
                              cwd: nil, project: nil, repoName: nil, origin: origin("service launchd", .service),
                              path: "/usr/bin/ssh")
        let entry = Entries.build(snapshot(servers: [tunnel]))[0]
        XCTAssertEqual(entry.title, "Tunnel SSH vers 203.0.113.5")
        XCTAssertEqual(entry.launcher, .macos)
        XCTAssertNil(entry.url)
    }

    func testOrphanExplanation() {
        let server = listener(pid: 14, port: 4329, origin: origin("orphelin", .orphan))
        let entry = Entries.build(snapshot(servers: [server]))[0]
        XCTAssertEqual(entry.launcher, .orphan)
        XCTAssertTrue(entry.explanation.contains("session"), entry.explanation)
        XCTAssertTrue(entry.explanation.contains("vérifie"), entry.explanation)
    }

    // MARK: Regroupement et fusion

    func testScriptsGrouped() {
        let codex = origin("Codex", .agent, ["Python -u ensemble.py candidate", "codex", "ChatGPT"])
        let scripts = (0..<6).map { index in
            process(pid: Int32(100 + index), name: "pypy3", detail: "replay.py candidate", cpu: 8.2,
                    command: "/tmp/pypy3 /private/tmp/run-\(index)/replay.py candidate tree", origin: codex,
                    cwd: "/private/tmp/run-\(index)")
        }
        let entries = Entries.build(snapshot(top: scripts))
        XCTAssertEqual(entries.count, 1)
        let group = entries[0]
        XCTAssertEqual(group.title, "6 scripts Python replay.py")
        XCTAssertEqual(group.count, 6)
        XCTAssertEqual(group.launcher, .codex)
        XCTAssertEqual(group.cpu, 8.2 * 6, accuracy: 0.001)
        XCTAssertTrue(group.confirm)
        guard case let .group(targets) = group.target else { return XCTFail("cible attendue : groupe") }
        XCTAssertEqual(targets.count, 6)
    }

    func testSingleScriptTitle() {
        let script = process(pid: 200, name: "python3", detail: "replay.py", cpu: 3,
                             command: "python3 replay.py", origin: origin("Claude", .agent))
        XCTAssertEqual(Entries.build(snapshot(top: [script]))[0].title, "Script Python replay.py")
    }

    func testMCPServersGroupedByPackage() {
        let claude = origin("Claude", .agent)
        let items = [
            process(pid: 210, name: "node", detail: "exec rea-agents@6.7.0", cpu: 0.1, command: "npm exec rea-agents@6.7.0 mcp", origin: claude),
            process(pid: 211, name: "node", detail: "exec rea-agents@6.7.0", cpu: 0.1, command: "npm exec rea-agents@6.7.0 mcp", origin: claude),
            process(pid: 212, name: "node", detail: "exec other-tool@1.0.0", cpu: 0.1, command: "npm exec other-tool@1.0.0", origin: claude),
        ]
        let titles = Set(Entries.build(snapshot(top: items)).map(\.title))
        XCTAssertEqual(titles, ["2 serveurs MCP rea-agents", "Script Node other-tool"])
    }

    func testGenericNameGetsApp() {
        let helper = process(pid: 220, name: "node", detail: nil, cpu: 0.5, command: "node", origin: origin("Elgato Stream Deck", .app))
        XCTAssertEqual(Entries.build(snapshot(top: [helper]))[0].title, "node (Elgato Stream Deck)")
    }

    func testLockedNotGrouped() {
        let codex = origin("Codex", .agent)
        let items = [
            process(pid: 300, name: "pypy3", detail: "replay.py", cpu: 8, command: "pypy3 replay.py", origin: codex),
            process(pid: 301, name: "pypy3", detail: "replay.py", cpu: 8, command: "pypy3 replay.py", origin: codex,
                    verdict: .locked("Autre utilisateur")),
        ]
        XCTAssertEqual(Entries.build(snapshot(top: items)).count, 2)
    }

    func testServerMergedWithTopItem() {
        let server = listener(pid: 400, port: 5173)
        let top = process(pid: 400, name: "node", detail: "vite", cpu: 12, rssKB: 900_000,
                          command: server.command, origin: origin("Claude", .agent))
        let entries = Entries.build(snapshot(servers: [server], top: [top]))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .server)
        XCTAssertEqual(entries[0].cpu, 12, accuracy: 0.001)
        XCTAssertEqual(entries[0].rssKB, 900_000)
    }

    func testPortMergedIntoApp() {
        let archicad = app("Archicad", pids: [500, 501])
        let port = listener(pid: 501, port: 19724, name: "Archicad", summary: nil, command: "Archicad", cwd: nil,
                            project: nil, repoName: nil, origin: origin("macOS", .app), isDev: false,
                            path: "/Applications/Archicad.app/Contents/MacOS/Archicad")
        let entries = Entries.build(snapshot(others: [port], top: [archicad]))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].kind, .app)
        XCTAssertEqual(entries[0].ports, [19724])
        XCTAssertEqual(entries[0].launcher, .apps)
    }

    func testContainers() {
        let docker = DockerState.running([Container(id: "abc", name: "db", image: "postgres:16", status: "Up 2 hours", ports: "5432")])
        let entry = Entries.build(snapshot(docker: docker))[0]
        XCTAssertEqual(entry.launcher, .docker)
        XCTAssertEqual(entry.kind, .container)
        XCTAssertFalse(entry.confirm)
    }

    func testNotableAndTopConsumer() {
        let quiet = process(pid: 600, name: "osascript", detail: nil, cpu: 0.2, rssKB: 14_000, command: "osascript",
                            origin: origin("Claude", .agent))
        let busy = process(pid: 601, name: "pypy3", detail: "replay.py", cpu: 40, command: "pypy3 replay.py",
                           origin: origin("Codex", .agent))
        let entries = Entries.build(snapshot(top: [quiet, busy]))
        XCTAssertFalse(entries.first { $0.pids == [600] }!.isNotable)
        XCTAssertTrue(entries.first { $0.pids == [601] }!.isNotable)
        let consumer = Entries.topConsumer(entries, byMemory: false)
        XCTAssertEqual(consumer?.0, .codex)
        XCTAssertEqual(consumer?.1 ?? 0, 40, accuracy: 0.001)
    }

    func testSortByNameCPUAndMemory() {
        let claude = origin("Claude", .agent)
        let items = [
            process(pid: 800, name: "Beta", detail: nil, cpu: 1, rssKB: 100_000, command: "Beta", origin: claude),
            // 4 Go sur 16 Go : 25 % de la mémoire, pèse plus que 20 % du CPU.
            process(pid: 801, name: "zeta", detail: nil, cpu: 0, rssKB: 4 * 1024 * 1024, command: "zeta", origin: claude),
            process(pid: 802, name: "alpha", detail: nil, cpu: 20, rssKB: 10_000, command: "alpha", origin: claude),
        ]
        let entries = Entries.build(snapshot(top: items))
        let memory = 16.0 * 1024 * 1024
        XCTAssertEqual(Entries.sorted(entries, by: .name).map(\.title), ["alpha", "Beta", "zeta"])
        XCTAssertEqual(Entries.sorted(entries, by: .cpu).map(\.title), ["alpha", "Beta", "zeta"])
        XCTAssertEqual(Entries.sorted(entries, by: .memory).map(\.title), ["zeta", "Beta", "alpha"])
        // Place pour deux lignes : les plus lourdes selon le critère, puis dans l'ordre du tri.
        XCTAssertEqual(Entries.top(entries, 2, by: .cpu, physicalMemoryKB: memory).map(\.title), ["alpha", "Beta"])
        XCTAssertEqual(Entries.top(entries, 2, by: .memory, physicalMemoryKB: memory).map(\.title), ["zeta", "Beta"])
        XCTAssertEqual(Entries.top(entries, 2, by: .name, physicalMemoryKB: memory).map(\.title), ["alpha", "zeta"])
    }

    func testLauncherOrderFollowsSort() {
        // Cas réel : macOS (Spotlight) consomme le plus, mais son groupe venait en dernier, sous 30 apps à 0 %.
        let items = [
            process(pid: 900, name: "mds_stores", detail: nil, cpu: 16, rssKB: 50_000, command: "mds_stores",
                    origin: nil, verdict: .locked("Processus du système")),
            app("Xcode", pids: [901], cpu: 11, rssKB: 800_000),
            process(pid: 902, name: "node", detail: nil, cpu: 0, rssKB: 7_000, command: "node serve.js",
                    origin: origin("launchd", .orphan)),
        ]
        let entries = Entries.build(snapshot(top: items))
        XCTAssertEqual(Entries.launchers(entries, by: .name), [.orphan, .apps, .macos])
        XCTAssertEqual(Entries.launchers(entries, by: .cpu), [.macos, .apps, .orphan])
        XCTAssertEqual(Entries.launchers(entries, by: .memory), [.apps, .macos, .orphan])
    }

    // MARK: Serveurs locaux

    func testContainerPublishedPorts() {
        XCTAssertEqual(Entries.publishedPorts("0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp"), [5432])
        XCTAssertEqual(Entries.publishedPorts("0.0.0.0:8080->80/tcp, 0.0.0.0:3000-3001->3000-3001/tcp"), [3000, 8080])
        // Port seulement exposé dans le conteneur : rien d'accessible depuis le Mac.
        XCTAssertEqual(Entries.publishedPorts("5432/tcp"), [])
        XCTAssertEqual(Entries.publishedPorts(""), [])
    }

    func testLocalServers() {
        let site = listener(pid: 1000, port: 5173)
        let archicad = app("Archicad", pids: [1001])
        let archicadPort = listener(pid: 1001, port: 19724, name: "Archicad", summary: nil, command: "Archicad",
                                    cwd: nil, project: nil, repoName: nil, origin: origin("macOS", .app), isDev: false,
                                    path: "/Applications/Archicad.app/Contents/MacOS/Archicad")
        let quietApp = app("Notes", pids: [1002])
        let script = process(pid: 1003, name: "pypy3", detail: "replay.py", cpu: 40, command: "pypy3 replay.py",
                             origin: origin("Codex", .agent))
        let docker = DockerState.running([
            Container(id: "a", name: "db", image: "postgres:16", status: "Up", ports: "0.0.0.0:5432->5432/tcp"),
            Container(id: "b", name: "worker", image: "busybox", status: "Up", ports: ""),
        ])
        let entries = Entries.build(snapshot(servers: [site], others: [archicadPort],
                                             top: [archicad, quietApp, script], docker: docker))
        let local = Entries.localServers(entries)
        XCTAssertEqual(Set(local.map(\.title)), ["Archicad", "db", "Site Atelier"])
        XCTAssertEqual(entries.first { $0.title == "db" }?.ports, [5432])
        XCTAssertEqual(Entries.localServerSections(local).map(\.kinds), [[.server], [.container], [.app, .process, .port]])
    }

    func testListeningSubtitle() {
        let site = Entries.build(snapshot(servers: [listener(pid: 1100, port: 5173)]))[0]
        XCTAssertEqual(Entries.listeningSubtitle(site), site.subtitle)
        // App à plusieurs ports : son sous-titre ne les montre pas, la vue des serveurs locaux les ajoute.
        let app = app("Figma", pids: [1101, 1102, 1103])
        let ports = [7000, 7001, 7002].enumerated().map { index, port in
            listener(pid: Int32(1101 + index), port: port, name: "Figma", summary: nil, command: "Figma", cwd: nil,
                     project: nil, repoName: nil, origin: origin("macOS", .app), isDev: false,
                     path: "/Applications/Figma.app/Contents/MacOS/Figma")
        }
        let entry = Entries.build(snapshot(others: ports, top: [app]))[0]
        XCTAssertEqual(entry.subtitle, "3 processus")
        XCTAssertEqual(Entries.listeningSubtitle(entry), ":7000 :7001 :7002 · 3 processus")
    }

    func testFriendlySystemName() {
        let windowServer = process(pid: 700, name: "WindowServer", detail: nil, cpu: 2.7, command: "WindowServer",
                                   origin: nil, verdict: .locked("Processus critique"))
        let entry = Entries.build(snapshot(top: [windowServer]))[0]
        XCTAssertEqual(entry.title, "Affichage de macOS")
        XCTAssertEqual(entry.technicalName, "WindowServer")
        XCTAssertEqual(entry.launcher, .macos)
    }
}
