import AppKit
import XCTest

@testable import SenseControl

@MainActor
final class AppUpdatesTests: XCTestCase {
    final class Stub: UpdateEngine {
        var automaticallyChecksForUpdates = true
        var automaticallyDownloadsUpdates = true
        var allowsAutomaticUpdates = true
        var canCheckForUpdates = true
        var manualChecks = 0
        func checkForUpdates() { manualChecks += 1 }
    }

    private var version: AppVersion {
        AppVersion(info: ["CFBundleShortVersionString": "1.11.0", "CFBundleVersion": "25"])
    }

    func testReadsMarketingAndBuildVersionsWithoutHardcoding() {
        XCTAssertEqual(version.label, "1.11.0 (25)")
        XCTAssertEqual(AppVersion(info: ["CFBundleShortVersionString": "2.3.1"]).label, "2.3.1")
        XCTAssertEqual(AppVersion(info: [:]).label, "Development")
    }

    func testDisablingChecksClearsSilentInstallsUntilExplicitlyReenabled() {
        let engine = Stub()
        let updates = AppUpdates(engine: engine)
        XCTAssertTrue(updates.installs)
        updates.checks = false
        XCTAssertFalse(engine.automaticallyDownloadsUpdates)
        XCTAssertFalse(engine.automaticallyChecksForUpdates)
        updates.installs = true
        XCTAssertFalse(engine.automaticallyDownloadsUpdates)
        updates.checks = true
        XCTAssertFalse(updates.installs)
        updates.installs = true
        XCTAssertTrue(engine.automaticallyDownloadsUpdates)
    }

    func testExistingPreferencesAreRespectedAndExternalChangesAreReflected() {
        let engine = Stub()
        engine.automaticallyChecksForUpdates = false
        engine.automaticallyDownloadsUpdates = false
        let updates = AppUpdates(engine: engine)
        XCTAssertFalse(updates.checks)
        engine.automaticallyChecksForUpdates = true
        XCTAssertTrue(updates.checks)
        XCTAssertFalse(updates.installs)
        engine.allowsAutomaticUpdates = false
        updates.installs = true
        XCTAssertFalse(engine.automaticallyDownloadsUpdates)
    }

    func testManualCheckWhileAutomaticChecksOffAndNoOverlappingChecks() {
        let engine = Stub()
        let updates = AppUpdates(engine: engine)
        updates.checks = false
        updates.check()
        XCTAssertEqual(engine.manualChecks, 1)
        engine.canCheckForUpdates = false
        updates.check()
        XCTAssertEqual(engine.manualChecks, 1)
    }

    func testManualCheckWithLegacyReleaseReportsMissingFeedOnlyOnce() async {
        let engine = Stub()
        let reported = expectation(description: "Legacy Release without an appcast")
        let updates = AppUpdates(engine: engine, feedMissing: { true }, reportMissing: { reported.fulfill() })
        updates.check()
        updates.check()
        XCTAssertFalse(updates.canCheck)
        await fulfillment(of: [reported], timeout: 2)
        XCTAssertTrue(updates.canCheck)
        XCTAssertEqual(engine.manualChecks, 0)
    }

    func testManualCheckUsesSparkleWhenFeedIsPresent() async {
        let engine = Stub()
        let checked = expectation(description: "Availability check")
        let updates = AppUpdates(
            engine: engine,
            feedMissing: {
                checked.fulfill()
                return false
            },
            reportMissing: { XCTFail("Unexpected missing feed notice") })
        updates.check()
        await fulfillment(of: [checked], timeout: 2)
        XCTAssertEqual(engine.manualChecks, 1)
    }

    func testMenuAndSettingsShareUpdateOptions() throws {
        _ = NSApplication.shared
        let engine = Stub()
        let updates = AppUpdates(engine: engine, version: version)
        let menu = NSMenu()
        updates.populate(menu)
        XCTAssertTrue(try XCTUnwrap(menu.item(withTitle: "Sense control 1.11.0 (25)")).isSectionHeader)
        XCTAssertEqual(menu.item(withTitle: "Install Updates on Quit")?.state, .on)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Automatically Check for Updates"))
        XCTAssertFalse(updates.checks)
        XCTAssertFalse(updates.installs)
        menu.removeAllItems()
        updates.populate(menu)
        menu.update()
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "Install Updates on Quit")).isEnabled)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Check for Updates…"))
        XCTAssertEqual(engine.manualChecks, 1)
    }

    func testSourceBuildDoesNotClaimAutomaticUpdates() {
        _ = NSApplication.shared
        let updates = AppUpdates()
        let menu = NSMenu()
        updates.populate(menu)
        XCTAssertFalse(updates.supported)
        XCTAssertNotNil(menu.item(withTitle: "View Releases on GitHub…"))
        XCTAssertNil(menu.item(withTitle: "Check for Updates…"))
        XCTAssertEqual(
            AppUpdates.releases.absoluteString,
            "https://github.com/carlzhangxuan/GPT-controller/releases/latest")
    }
}
