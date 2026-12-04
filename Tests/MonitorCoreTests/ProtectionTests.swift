import XCTest
@testable import MonitorCore

final class ProtectionTests: XCTestCase {
    private func verdict(_ path: String, args: String? = nil, pid: Int32 = 900, uid: UInt32 = 501) -> Verdict {
        Protection.verdict(path: path, args: args ?? path, pid: pid, uid: uid, ownPID: 4242, ownUID: 501)
    }

    private func isLocked(_ v: Verdict) -> Bool {
        if case .locked = v { return true }
        return false
    }

    func testProtectionSystem() {
        XCTAssertTrue(isLocked(verdict("/opt/homebrew/bin/node", uid: 0)))
        XCTAssertTrue(isLocked(verdict("/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")))
        XCTAssertTrue(isLocked(verdict("/usr/libexec/rapportd")))
        XCTAssertTrue(isLocked(verdict("/usr/sbin/cfprefsd")))
        XCTAssertTrue(isLocked(verdict("/some/where/WindowServer")))
        XCTAssertTrue(isLocked(verdict("/sbin/launchd", pid: 1)))
        XCTAssertTrue(isLocked(verdict("/Users/alex/Documents/DEV/MenuBar Monitor/build/MenuBar Monitor.app/Contents/MacOS/MenuBarMonitor", pid: 4242)))
        XCTAssertTrue(isLocked(verdict("")))
    }

    func testProtectionAgents() {
        XCTAssertTrue(isLocked(verdict("/Applications/Claude.app/Contents/MacOS/Claude")))
        XCTAssertTrue(isLocked(verdict("/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper")))
        XCTAssertTrue(isLocked(verdict("/Users/alex/Library/Application Support/Claude/claude-code/2.1.0/claude")))
        XCTAssertTrue(isLocked(verdict("/Users/alex/.local/bin/claude")))
        XCTAssertTrue(isLocked(verdict("/Applications/Codex.app/Contents/MacOS/Codex")))
        XCTAssertTrue(isLocked(verdict("/Applications/ChatGPT.app/Contents/MacOS/ChatGPT")))
        XCTAssertTrue(isLocked(verdict("/opt/homebrew/bin/codex")))
        XCTAssertTrue(isLocked(verdict("/opt/homebrew/bin/node", args: "node /opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js")))
        XCTAssertTrue(isLocked(verdict("/opt/homebrew/bin/node", args: "node /x/@anthropic-ai/claude-code/cli.js")))
        XCTAssertEqual(verdict("/opt/homebrew/bin/node", args: "node /x/node_modules/.bin/vite"), .allowed)
        XCTAssertEqual(verdict("/usr/bin/python3", args: "python3 -m http.server 8765"), .allowed)
        XCTAssertEqual(verdict("/Applications/Arc.app/Contents/MacOS/Arc"), .allowed)
    }
}
