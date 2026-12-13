import XCTest

@testable import SenseControl

final class CodexReplyClientTests: XCTestCase {
    typealias Failure = CodexReplyClient.Failure

    // Each test launches only this temporary fake, never an installed CLI.
    private func stub(
        _ body: String, status: String = "Logged in using ChatGPT", timeout: Duration = .seconds(5)
    ) throws -> CodexReplyClient {
        let executable = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let script = """
        #!/bin/sh
        if [ "$*" = 'login status' ]; then
            echo '\(status)' >&2
            exit 0
        fi
        [ "$1" = exec ] || exit 2
        \(body)
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: executable) }
        return CodexReplyClient(executable: executable, timeout: timeout)
    }

    func testPrivateInputAndReadOnlyArguments() async throws {
        let client = try stub("""
            [ -z "$OPENAI_API_KEY$CODEX_API_KEY$CODEX_ACCESS_TOKEN$CODEX_HOME" ] || exit 3
            [ -z "$(ls -A)" ] || exit 4
            printf '%s\\n' "$PWD" "$@"
            echo 'private progress' >&2
            cat
            """)
        let quoted = "Untrusted $(echo test) \\\"你好\\\""
        let text = try await client.generate(prompt: quoted, model: "gpt-6.1-terra")
        let lines = text.components(separatedBy: "\n")
        let args = lines.dropFirst().dropLast()
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(lines.first)))
        XCTAssertEqual(lines.last, quoted)
        XCTAssertFalse(args.contains(where: { $0.contains("Untrusted") }))
        XCTAssertFalse(text.contains("private progress"))
        XCTAssertEqual(Array(args.suffix(3)), ["--model", "gpt-6.1-terra", "-"])
        for option in ["--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "--sandbox",
            "read-only", "approval_policy=\"never\"", "web_search=\"disabled\"", "mcp_servers={}",
            "project_doc_max_bytes=0", "history.persistence=\"none\""]
        {
            XCTAssertTrue(args.contains(option), option)
        }
        let features = try XCTUnwrap(args.first { $0.hasPrefix("features=") })
        for name in ["memories", "apps", "plugins", "shell_tool", "hooks", "multi_agent", "computer_use",
            "image_generation", "browser_use"]
        {
            XCTAssertTrue(features.contains("\(name)=false"), name)
        }
        XCTAssertFalse(args.contains("--ignore-rules"))
    }

    func testDefaultModelAndLargePipesDoNotDeadlock() async throws {
        let client = try stub("""
            case "$*" in *--model*) exit 5 ;; esac
            head -c 100000 /dev/zero >&2
            wc -c | tr -d ' '
            """)
        let result = try await client.generate(prompt: String(repeating: "a", count: 80000), model: nil)
        XCTAssertEqual(result, "80000")
    }

    func testNoChatGPTLoginAndInvalidModelAreRejected() async throws {
        let client = try stub("echo unexpected", status: "Logged in using an API key")
        await expect(.login, client)
        await expect(.model, client, model: "--another-flag")
        await expect(.missing, CodexReplyClient(executable: nil))
    }

    func testEmptyExcessAndPrivateFailureOutput() async throws {
        await expect(.empty, try stub("cat >/dev/null"))
        await expect(.output, try stub("head -c 30000 /dev/zero"))
        await expect(.limit, try stub("cat >&2; echo '使用上限' >&2; exit 1"))
        await expect(.network, try stub("cat >&2; echo 'network failure' >&2; exit 1"))
        await expect(.failed, try stub("cat >&2; exit 1"))
    }

    func testTimeoutAndCancellationDoNotWaitForTheChild() async throws {
        let slow = try stub("exec sleep 5", timeout: .milliseconds(200))
        let started = ContinuousClock.now
        await expect(.timeout, slow)
        let task = Task { try await slow.generate(prompt: "Private words", model: nil) }
        try await Task.sleep(for: .milliseconds(80))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertLessThan(started.duration(to: .now), .seconds(2))
    }

    private func expect(_ failure: Failure, _ client: CodexReplyClient, model: String? = nil) async {
        do {
            _ = try await client.generate(prompt: "Private words", model: model)
            XCTFail("Expected \(failure)")
        } catch {
            XCTAssertEqual(error as? Failure, failure)
            XCTAssertFalse(error.localizedDescription.contains("Private words"))
        }
    }
}
