import XCTest
@testable import MacFreeUp

final class UpdaterTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(Version.isNewer("0.2.0", than: "0.1.9"))
        XCTAssertTrue(Version.isNewer("0.10.0", than: "0.9.0"))
        XCTAssertTrue(Version.isNewer("1.0.0", than: "0.99.99"))
        XCTAssertFalse(Version.isNewer("0.1.0", than: "0.1.0"))
        XCTAssertFalse(Version.isNewer("0.1.0", than: "0.2.0"))
        XCTAssertFalse(Version.isNewer("0.3.0-beta", than: "0.2.0"))
        XCTAssertFalse(Version.isNewer("garbage", than: "0.1.0"))
    }

    func testParsesGitHubRelease() throws {
        let json = #"""
        {"tag_name":"v0.2.0","html_url":"https://github.com/seba2390/MacFreeUp/releases/tag/v0.2.0","draft":false,"prerelease":false,
         "body":"### Added\n\n- Updates\n\n## Install\n\nbrew …",
         "assets":[{"name":"MacFreeUp-v0.2.0-macos-universal.zip","browser_download_url":"https://example.com/a.zip","size":2400000},
                   {"name":"MacFreeUp-v0.2.0-macos-universal.zip.sha256","browser_download_url":"https://example.com/a.zip.sha256","size":103}]}
        """#
        let r = try XCTUnwrap(Release.parse(Data(json.utf8)))
        XCTAssertEqual(r.version, "0.2.0")
        XCTAssertEqual(r.notes, "### Added\n\n- Updates")
        XCTAssertEqual(r.zip?.size, 2_400_000)
        XCTAssertEqual(r.checksum?.url.absoluteString, "https://example.com/a.zip.sha256")
    }

    func testPrereleasesAreNotOffered() throws {
        let json = #"{"tag_name":"v0.3.0-beta","html_url":"https://x","draft":false,"prerelease":true,"body":"","assets":[]}"#
        XCTAssertNil(try Release.parse(Data(json.utf8)))
    }

    func testChangelogSectionsBetweenVersions() {
        let changelog = """
        # Changelog

        ## [Unreleased]

        - not yet

        ## [0.3.0] - 2027-01-02

        - three

        ## [0.2.0] - 2027-01-01

        - two

        ## [0.1.0] - 2026-12-12

        - one

        [0.1.0]: https://github.com/x
        """
        XCTAssertEqual(Changelog.notes(in: changelog, after: "0.1.0", upTo: "0.3.0"),
                       "## MacFreeUp 0.3.0\n\n- three\n\n## MacFreeUp 0.2.0\n\n- two")
        XCTAssertEqual(Changelog.notes(in: changelog, after: "0.1.0", upTo: "0.2.0"), "## MacFreeUp 0.2.0\n\n- two")
        XCTAssertNil(Changelog.notes(in: changelog, after: "0.3.0", upTo: "0.3.0"))
    }

    func testMarkdownBlocks() {
        let blocks = MarkdownNotes.blocks("### Added\n\n- **One** thing\n  that wraps\n- Two\n\nA paragraph")
        XCTAssertEqual(blocks, [.heading("Added", level: 3), .bullet("**One** thing that wraps"), .bullet("Two"), .paragraph("A paragraph")])
    }

    func testBundledChangelogHasTheCurrentVersion() throws {
        let changelog = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/MacFreeUpTests/UpdaterTests.swift", with: "CHANGELOG.md"), encoding: .utf8)
        let plist = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/MacFreeUpTests/UpdaterTests.swift", with: "Resources/Info.plist"), encoding: .utf8)
        let version = try XCTUnwrap(plist.range(of: #"<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>"#, options: .regularExpression)
            .map { String(plist[$0]) }?.components(separatedBy: "<string>").last?.replacingOccurrences(of: "</string>", with: ""))
        XCTAssertTrue(changelog.contains("## [\(version)]"), "CHANGELOG.md needs a section for \(version)")
    }
}
