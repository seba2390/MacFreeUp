import XCTest
@testable import MacFreeUp

final class HelperTests: XCTestCase {
    func testDockerSizes() {
        XCTAssertEqual(Docker.parseSize("0B"), 0)
        XCTAssertEqual(Docker.parseSize("1.5GB"), 1_500_000_000)
        XCTAssertEqual(Docker.parseSize("512.3MB (40%)"), 512_300_000)
        XCTAssertEqual(Docker.parseSize("12kB"), 12_000)
    }

    func testDuplicateDownloadNames() {
        XCTAssertEqual(Clutter.originalName(of: "Report (1).pdf"), "Report.pdf")
        XCTAssertEqual(Clutter.originalName(of: "Report(2).pdf"), "Report.pdf")
        XCTAssertEqual(Clutter.originalName(of: "archive (12)"), "archive")
        XCTAssertNil(Clutter.originalName(of: "Report.pdf"))
    }

    func testOldVersionsKeepNewestAndLinked() throws {
        let dir = try temporaryDirectory()
        for v in ["1.2.0", "1.10.0", "1.9.3"] {
            try FileManager.default.createDirectory(atPath: dir + "/versions/" + v, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(atPath: dir + "/launcher", withDestinationPath: dir + "/versions/1.2.0")
        let old = Clutter.oldVersions(in: dir + "/versions", launcher: dir + "/launcher")
        XCTAssertEqual(old, [dir + "/versions/1.9.3"])
    }

    func testObsoleteExtensions() throws {
        let dir = try temporaryDirectory()
        try FileManager.default.createDirectory(atPath: dir + "/pub.ext-1.0.0", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: dir + "/pub.ext-2.0.0", withIntermediateDirectories: true)
        try #"{"pub.ext-1.0.0":true,"gone-0.1":true,"../escape":true}"#.write(toFile: dir + "/.obsolete", atomically: true, encoding: .utf8)
        XCTAssertEqual(Clutter.obsoleteExtensions(in: [dir]), [dir + "/pub.ext-1.0.0"])
    }

    func testCleaningItemsAndFolders() throws {
        let dir = try temporaryDirectory()
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir + "/cache/sub", withIntermediateDirectories: true)
        fm.createFile(atPath: dir + "/cache/sub/a", contents: Data([1, 2, 3]))
        fm.createFile(atPath: dir + "/item", contents: Data([1]))
        fm.createFile(atPath: dir + "/keep", contents: Data([1]))

        let folder = CleanTarget(id: "t1", title: "", detail: "", symbol: "", category: .developer, paths: [dir + "/cache"])
        XCTAssertEqual(CleanTarget.clean(folder), 0)
        XCTAssertTrue(fm.fileExists(atPath: dir + "/cache"), "the folder itself stays")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir + "/cache"), [])

        let items = CleanTarget(id: "t2", title: "", detail: "", symbol: "", category: .misc, paths: [dir + "/item"], deleteItems: true)
        XCTAssertEqual(CleanTarget.clean(items), 0)
        XCTAssertFalse(fm.fileExists(atPath: dir + "/item"))
        XCTAssertTrue(fm.fileExists(atPath: dir + "/keep"))
    }

    func testOlderThanKeepsRecentFiles() throws {
        let dir = try temporaryDirectory()
        let fm = FileManager.default
        fm.createFile(atPath: dir + "/old", contents: Data([1]))
        fm.createFile(atPath: dir + "/new", contents: Data([1]))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -40 * 86_400)], ofItemAtPath: dir + "/old")
        let t = CleanTarget(id: "t", title: "", detail: "", symbol: "", category: .ai, paths: [dir], olderThanDays: 30)
        XCTAssertEqual(CleanTarget.clean(t), 0)
        XCTAssertFalse(fm.fileExists(atPath: dir + "/old"))
        XCTAssertTrue(fm.fileExists(atPath: dir + "/new"))
    }

    private func temporaryDirectory() throws -> String {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("MacFreeUpTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: dir) }
        return (dir as NSString).resolvingSymlinksInPath
    }
}
