import XCTest
@testable import MacFreeUp

final class CatalogTests: XCTestCase {
    private let catalog = CleanTarget.catalog(sessionAgeDays: 30)

    func testIDsAreUnique() {
        let ids = catalog.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "duplicate ids: \(ids.filter { id in ids.filter { $0 == id }.count > 1 })")
    }

    func testPathsAreAbsolute() {
        for t in catalog {
            for p in t.paths { XCTAssertTrue(p.hasPrefix("/"), "\(t.id): \(p)") }
        }
    }

    /// Emptying any of these would destroy user data or the system, so no target may name them.
    func testNoTargetIsAProtectedFolder() {
        let h = NSHomeDirectory()
        let protected: Set<String> = [
            "/", h, h + "/Library", h + "/Library/Application Support", h + "/Library/Caches",
            h + "/Library/Preferences", h + "/Library/Containers", h + "/Library/Group Containers",
            h + "/Documents", h + "/Desktop", h + "/Downloads", h + "/Pictures", h + "/Movies", h + "/Music",
            h + "/.ssh", h + "/.config", h + "/.local", h + "/.local/share", h + "/.cache",
            "/Applications", "/System", "/Library", "/usr", "/opt/homebrew",
        ]
        for t in catalog {
            for p in t.paths {
                XCTAssertFalse(protected.contains((p as NSString).standardizingPath), "\(t.id) targets \(p)")
            }
        }
    }

    func testItemsWithoutWarningAreRecreatedOrDuplicates() {
        // Leftover rows delete app data: they must never be part of bulk cleaning.
        for t in catalog where t.category == .leftovers {
            XCTAssertFalse(t.isSafe, t.id)
        }
    }
}
