import Foundation
import XCTest

@testable import SenseControl

final class GeneralScriptTests: XCTestCase {
    private func fixture(_ name: String = "selected.sh", _ source: String = "exit 0") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(source.utf8).write(to: url)
        return url
    }

    func testSelectionPersistsOnlyLocalPathAndDigest() throws {
        for ext in ["sh", "command", "zsh", "bash", "applescript", "scpt"] {
            let url = try fixture("my file.\(ext)")
            let script = try GeneralScript.select(url)
            XCTAssertEqual(script.path, url.path)
            XCTAssertTrue(script.isValid)
            let data = try JSONEncoder().encode(script)
            let fields = try JSONDecoder().decode([String: String].self, from: data)
            XCTAssertEqual(Set(fields.keys), ["path", "digest"])
            XCTAssertEqual(fields["digest"]?.count, 64)
            XCTAssertEqual(try JSONDecoder().decode(GeneralScript.self, from: data), script)
        }
    }

    func testDisallowsRemoteUnsupportedEmptyOversizedAndSymlink() throws {
        XCTAssertThrowsError(try GeneralScript.select(URL(string: "https://example.invalid/test.sh")!))
        XCTAssertThrowsError(try GeneralScript.select(URL(string: "file://example.invalid/test.sh")!))
        XCTAssertThrowsError(try GeneralScript.select(fixture("bad.txt")))
        let file = try fixture("empty.sh", "")
        XCTAssertThrowsError(try GeneralScript.select(file))
        try Data(repeating: 32, count: 1_048_577).write(to: file)
        XCTAssertThrowsError(try GeneralScript.select(file))
        let link = file.deletingLastPathComponent().appendingPathComponent("link.sh")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture())
        XCTAssertThrowsError(try GeneralScript.select(link))
    }

    @MainActor private func run(_ script: GeneralScript, timeout: Duration = .seconds(5)) async throws {
        let runner = GeneralScriptRunner(timeout: timeout)
        try await withCheckedThrowingContinuation { continuation in
            runner.run(script) { continuation.resume(with: $0) }
        }
        XCTAssertFalse(runner.isRunning)
    }

    @MainActor func testVerifiedCopyUsesSourceFolderAndCleansUp() async throws {
        let url = try fixture("abc ' & test.sh", "printf '%s' \"$0\" > result")
        try await run(GeneralScript.select(url))
        let result = url.deletingLastPathComponent().appendingPathComponent("result")
        let copyPath = try String(contentsOf: result, encoding: .utf8)
        XCTAssertFalse(copyPath.isEmpty)
        XCTAssertNotEqual(copyPath, url.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor func testChangedScriptRequiresReselection() async throws {
        let url = try fixture()
        let approved = try GeneralScript.select(url)
        try Data("exit 7".utf8).write(to: url)
        do {
            try await run(approved)
            XCTFail("A changed file must not run")
        } catch {
            XCTAssertEqual(error as? GeneralScript.Failure, .changed)
        }
        do {
            try await run(GeneralScript.select(url))
            XCTFail("A nonzero exit must report failure")
        } catch {
            XCTAssertEqual(error as? GeneralScript.Failure, .failed)
        }
    }

    @MainActor func testTimeout() async throws {
        let script = try GeneralScript.select(fixture("timeout.zsh", "exec /bin/sleep 2"))
        do {
            try await run(script, timeout: .milliseconds(100))
            XCTFail("Expected timeout")
        } catch {
            XCTAssertEqual(error as? GeneralScript.Failure, .timeout)
        }
    }

    @MainActor func testRejectsOverlapAndCancelsBeforeLaunch() async throws {
        let script = try GeneralScript.select(fixture())
        let runner = GeneralScriptRunner()
        let stopped = expectation(description: "Cancelled")
        let rejected = expectation(description: "Rejected")
        runner.run(script) { result in
            guard case let .failure(error) = result, error is CancellationError else {
                return XCTFail("Expected cancellation")
            }
            stopped.fulfill()
        }
        runner.run(script) { result in
            guard case let .failure(error) = result, error as? GeneralScript.Failure == .busy else {
                return XCTFail("Expected busy")
            }
            rejected.fulfill()
        }
        runner.cancel()
        await fulfillment(of: [stopped, rejected], timeout: 2)
        XCTAssertFalse(runner.isRunning)
    }
}
