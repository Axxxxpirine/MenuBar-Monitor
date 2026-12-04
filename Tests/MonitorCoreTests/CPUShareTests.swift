import XCTest
@testable import MonitorCore

final class CPUShareTests: XCTestCase {
    func testShareOfMac() {
        XCTAssertEqual(CPUShare.ofMac(100, cores: 12), 100.0 / 12, accuracy: 0.0001)
        XCTAssertEqual(CPUShare.ofMac(1200, cores: 12), 100, accuracy: 0.0001)
        XCTAssertEqual(CPUShare.ofMac(50, cores: 0), 50, accuracy: 0.0001)
    }

    func testLogicalCoresMatchesSysctl() {
        let cores = CPUShare.logicalCores()
        XCTAssertGreaterThan(cores, 0)
        XCTAssertEqual(cores, ProcessInfo.processInfo.processorCount)
    }

    func testTopItemsSumThenDivide() {
        let rows = [
            ProcRow(pid: 10, ppid: 1, uid: 501, cpu: 100, rssKB: 1000, args: "pypy3 a.py", path: "/tmp/pypy/bin/pypy3"),
            ProcRow(pid: 20, ppid: 1, uid: 501, cpu: 60, rssKB: 2000, args: "Arc", path: "/Applications/Arc.app/Contents/MacOS/Arc"),
            ProcRow(pid: 21, ppid: 20, uid: 501, cpu: 60, rssKB: 500, args: "Arc Helper",
                    path: "/Applications/Arc.app/Contents/Frameworks/Arc Helper.app/Contents/MacOS/Arc Helper"),
        ]
        let items = Collector.topItems(rows, cores: 12, verdict: { _ in .allowed })
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        XCTAssertEqual(byID["pid:10"]?.cpu ?? -1, 100.0 / 12, accuracy: 0.0001)
        XCTAssertEqual(byID["/Applications/Arc.app"]?.cpu ?? -1, 10, accuracy: 0.0001)
        XCTAssertEqual(items.sorted { $0.cpu > $1.cpu }.first?.id, "/Applications/Arc.app")
    }
}
