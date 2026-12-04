import XCTest
@testable import MonitorCore

final class ParsersTests: XCTestCase {
    func testParsePSWithSpaces() {
        let text = """
          812     1   501  12.5  204800 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome --flag
            1     0     0   0,0   15664 /sbin/launchd

        """
        let rows = Parsers.ps(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].pid, 812)
        XCTAssertEqual(rows[0].ppid, 1)
        XCTAssertEqual(rows[0].uid, 501)
        XCTAssertEqual(rows[0].cpu, 12.5, accuracy: 0.001)
        XCTAssertEqual(rows[0].rssKB, 204800)
        XCTAssertTrue(rows[0].args.hasPrefix("/Applications/Google Chrome.app"))
        XCTAssertEqual(rows[1].cpu, 0)
        XCTAssertEqual(rows[1].args, "/sbin/launchd")
    }

    func testParseLsofDedupesPorts() {
        let text = "p42\ncnode\nf3\nn*:5173\nf4\nn[::1]:5173\nf5\nn127.0.0.1:24678\np7\ncrapportd\nf3\nn*:58458\n"
        let result = Parsers.lsofListeners(text)
        XCTAssertEqual(result[42]?.name, "node")
        XCTAssertEqual(result[42]?.ports, [5173, 24678])
        XCTAssertEqual(result[7]?.ports, [58458])
    }

    func testParseDocker() {
        let text = #"{"ID":"abc","Names":"db","Image":"postgres:16","Status":"Up 2 hours","Ports":"0.0.0.0:5432->5432/tcp"}"# + "\n\n"
        let containers = Parsers.dockerPS(text)
        XCTAssertEqual(containers.count, 1)
        XCTAssertEqual(containers[0].id, "abc")
        XCTAssertEqual(containers[0].name, "db")
        XCTAssertEqual(containers[0].image, "postgres:16")
        XCTAssertEqual(containers[0].ports, "0.0.0.0:5432->5432/tcp")
    }

    func testProject() {
        let home = "/Users/alex"
        XCTAssertEqual(Paths.project(cwd: "/Users/alex/Documents/DEV/Mon projet/web", home: home), "Mon projet/web")
        XCTAssertEqual(Paths.project(cwd: "/Users/alex/Documents/DEV/Jeux/Mon jeu", home: home), "Jeux/Mon jeu")
        XCTAssertEqual(Paths.project(cwd: "/Users/alex/tmp", home: home), "tmp")
        XCTAssertNil(Paths.project(cwd: "/", home: home))
        XCTAssertEqual(Paths.project(cwd: "/Users/alex", home: home), "~")
        XCTAssertEqual(Paths.project(cwd: "/tmp/x", home: home), "/tmp/x")
    }

    func testSummary() {
        XCTAssertEqual(Paths.summary(args: "python3 -m http.server 8765", executable: "/usr/bin/python3"), "http.server 8765")
        XCTAssertEqual(Paths.summary(args: "node /x/node_modules/.bin/vite", executable: "/opt/homebrew/bin/node"), "vite")
        XCTAssertEqual(Paths.summary(args: "/opt/homebrew/bin/postgres -D /x", executable: "/opt/homebrew/bin/postgres"), "postgres")
        XCTAssertEqual(Paths.summary(args: "node --inspect /a/b/server.js", executable: "/opt/homebrew/bin/node"), "server.js")
    }

    func testDevServerClassification() {
        let home = "/Users/alex"
        XCTAssertTrue(Paths.looksLikeDevServer(name: "node", path: "/opt/homebrew/bin/node", cwd: "/Users/alex/Documents/DEV/X", home: home))
        XCTAssertTrue(Paths.looksLikeDevServer(name: "python3", path: "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python", cwd: "/tmp", home: home))
        XCTAssertFalse(Paths.looksLikeDevServer(name: "node", path: "/Users/alex/Library/Application Support/com.elgato.StreamDeck/NodeJS/24.22.1/node", cwd: "/Users/alex/Library/Application Support/com.elgato.StreamDeck/Plugins/x", home: home))
        XCTAssertFalse(Paths.looksLikeDevServer(name: "ESDDiscord", path: "/Users/alex/x/ESDDiscord", cwd: "/Users/alex/Library/Application Support/x", home: home))
        XCTAssertFalse(Paths.looksLikeDevServer(name: "Spotify", path: "/Applications/Spotify.app/Contents/MacOS/Spotify", cwd: "/", home: home))
        XCTAssertEqual(Paths.summary(args: "/tmp/pypy/bin/pypy3 replay.py candidate", executable: "/tmp/pypy/bin/pypy3"), "replay.py candidate")
    }

    func testAppBundle() {
        XCTAssertEqual(Paths.appBundle(of: "/Applications/Arc.app/Contents/Frameworks/Arc Helper.app/Contents/MacOS/Arc Helper"), "/Applications/Arc.app")
        XCTAssertNil(Paths.appBundle(of: "/opt/homebrew/bin/node"))
    }
}
