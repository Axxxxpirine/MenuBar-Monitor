import XCTest
@testable import MonitorCore

final class OriginTests: XCTestCase {
    private func row(_ pid: Int32, _ ppid: Int32, _ path: String, _ args: String? = nil) -> ProcRow {
        ProcRow(pid: pid, ppid: ppid, uid: 501, cpu: 0, rssKB: 0, args: args ?? path, path: path)
    }

    private func table(_ rows: [ProcRow]) -> [Int32: ProcRow] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0) })
    }

    func testClaudeCodeChain() {
        let rows = table([
            row(50, 40, "/opt/homebrew/bin/node", "node /x/node_modules/.bin/vite --port 5173"),
            row(40, 30, "/opt/homebrew/bin/node", "npm exec vite --port 5173"),
            row(30, 20, "/Users/alex/Library/Application Support/Claude/claude-code/2.1.330/x/claude.app/Contents/MacOS/claude"),
            row(20, 10, "/Applications/Claude.app/Contents/Helpers/disclaimer", "/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup"),
            row(10, 1, "/Applications/Claude.app/Contents/MacOS/Claude"),
        ])
        let origin = Origin.resolve(pid: 50, rows: rows, launchdJobs: [])
        XCTAssertEqual(origin.label, "Claude")
        XCTAssertEqual(origin.kind, .agent)
        XCTAssertEqual(origin.chain, ["npm exec vite --port 5173", "claude", "disclaimer --pgroup", "Claude"])
    }

    func testCodexChain() {
        let rows = table([
            row(50, 40, "/opt/homebrew/bin/node", "node vite"),
            row(40, 30, "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
            row(30, 20, "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Helpers/Codex (Aperitif).app/Contents/MacOS/Codex (Aperitif)"),
            row(20, 1, "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"),
        ])
        let origin = Origin.resolve(pid: 50, rows: rows, launchdJobs: [])
        XCTAssertEqual(origin.label, "Codex")
        XCTAssertEqual(origin.kind, .agent)
        XCTAssertEqual(origin.chain.last, "ChatGPT")
        XCTAssertEqual(origin.chain[1], "Codex (Aperitif)")
    }

    func testTerminalChain() {
        let rows = table([
            row(50, 40, "/usr/bin/python3", "python3 -m http.server"),
            row(40, 30, "/bin/zsh", "-zsh"),
            row(30, 20, "/usr/bin/login", "login -pf alex"),
            row(20, 1, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
        ])
        let origin = Origin.resolve(pid: 50, rows: rows, launchdJobs: [])
        XCTAssertEqual(origin.label, "Terminal")
        XCTAssertEqual(origin.kind, .app)
    }

    func testVSCodeUsesTopApp() {
        let rows = table([
            row(50, 40, "/opt/homebrew/bin/node", "node server.js"),
            row(40, 30, "/bin/zsh", "/bin/zsh -il"),
            row(30, 20, "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"),
            row(20, 1, "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"),
        ])
        XCTAssertEqual(Origin.resolve(pid: 50, rows: rows, launchdJobs: []).label, "VS Code")
    }

    func testOrphanAndService() {
        let rows = table([row(50, 1, "/opt/homebrew/bin/node"), row(60, 1, "/opt/homebrew/bin/postgres")])
        let orphan = Origin.resolve(pid: 50, rows: rows, launchdJobs: [60])
        XCTAssertEqual(orphan.kind, .orphan)
        XCTAssertEqual(orphan.label, "orphelin")
        XCTAssertEqual(Origin.resolve(pid: 60, rows: rows, launchdJobs: [60]).kind, .service)
    }

    func testAppOpenedByMacOSIsNotOrphan() {
        let rows = table([row(50, 1, "/Applications/Archicad 29/Archicad 29.app/Contents/MacOS/Archicad")])
        let origin = Origin.resolve(pid: 50, rows: rows, launchdJobs: [])
        XCTAssertEqual(origin.kind, .app)
        XCTAssertEqual(origin.label, "macOS")
    }

    func testNoAppInChain() {
        let rows = table([row(50, 40, "/usr/bin/ssh", "ssh -L 8765:localhost:8765 host"), row(40, 1, "/opt/homebrew/bin/tmux", "tmux")])
        let origin = Origin.resolve(pid: 50, rows: rows, launchdJobs: [])
        XCTAssertEqual(origin.kind, .process)
        XCTAssertEqual(origin.label, "tmux")
    }

    func testDurations() {
        XCTAssertEqual(Durations.short(40), "40 s")
        XCTAssertEqual(Durations.short(9 * 60 + 5), "9 min")
        XCTAssertEqual(Durations.short(3600 + 45 * 60), "1 h 45")
        XCTAssertEqual(Durations.short(2 * 3600), "2 h")
        XCTAssertEqual(Durations.short(2 * 86400 + 7 * 3600 + 120), "2 j 7 h")
        XCTAssertEqual(Durations.short(-5), "0 s")
    }

    func testGitBranch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mbm-git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("web/src"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: repo.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        XCTAssertEqual(Git.branch(forDirectory: repo.appendingPathComponent("web/src").path), "main")

        // Worktree : fichier .git qui pointe vers un dossier de métadonnées.
        let meta = repo.appendingPathComponent(".git/worktrees/feature")
        try FileManager.default.createDirectory(at: meta, withIntermediateDirectories: true)
        try "ref: refs/heads/feature/x\n".write(to: meta.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        let worktree = root.appendingPathComponent("wt")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: \(meta.path)\n".write(to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        XCTAssertEqual(Git.branch(forDirectory: worktree.path), "feature/x")

        let plain = root.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        XCTAssertNil(Git.branch(forDirectory: plain.path))
    }
}
