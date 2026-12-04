import XCTest
@testable import MonitorCore

final class StopperTests: XCTestCase {
    private func launchSleep() throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["60"]
        try process.run()
        return process
    }

    func testStopsChildProcess() throws {
        let process = try launchSleep()
        let pid = process.processIdentifier
        let path = Paths.executablePath(pid)
        XCTAssertEqual(path, "/bin/sleep")
        XCTAssertEqual(Stopper.stop(.process(pid: pid, path: path)), .stopped)
        XCTAssertTrue(Stopper.isGone(pid))
    }

    func testStopRefusesWhenPathChanged() throws {
        let process = try launchSleep()
        defer { process.terminate() }
        let result = Stopper.stop(.process(pid: process.processIdentifier, path: "/bin/cat"))
        XCTAssertEqual(result, .refused("Le processus a changé"))
        XCTAssertFalse(Stopper.isGone(process.processIdentifier))
    }

    func testStopGroup() throws {
        let first = try launchSleep(), second = try launchSleep()
        let targets = [first, second].map { StopTarget.process(pid: $0.processIdentifier, path: "/bin/sleep") }
        XCTAssertEqual(Stopper.stop(.group(targets)), .stopped)
        XCTAssertTrue(Stopper.isGone(first.processIdentifier))
        XCTAssertTrue(Stopper.isGone(second.processIdentifier))
    }

    func testStopGroupWithVanishedMember() throws {
        let gone = try launchSleep(), alive = try launchSleep()
        gone.terminate()
        gone.waitUntilExit()
        let targets = [gone, alive].map { StopTarget.process(pid: $0.processIdentifier, path: "/bin/sleep") }
        XCTAssertEqual(Stopper.stop(.group(targets)), .stopped)
        XCTAssertTrue(Stopper.isGone(alive.processIdentifier))
    }

    func testRefusesProtectedProcess() {
        XCTAssertEqual(Stopper.stop(.process(pid: 1, path: "/sbin/launchd")), .refused("Processus du système"))
    }

    func testDockerStateWhenSocketMissing() {
        XCTAssertEqual(Collector.dockerState(binary: "/nonexistent"), .notInstalled)
    }
}
