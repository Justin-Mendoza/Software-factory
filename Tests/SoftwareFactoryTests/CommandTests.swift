import FactoryCore
import XCTest
@testable import SoftwareFactory

final class CommandTests: XCTestCase {
    func testPushDestinationChecksEveryEffectiveGitURL() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        _ = try await Commands.run("git", ["init", "--quiet"], in: directory)
        _ = try await Commands.run("git", ["remote", "add", "origin", "https://github.com/Team/Expected.git"], in: directory)
        let project = Project(directory: directory.path, repository: "team/expected", base: "main")
        try await BuildRunner.verifyPushDestination(project, in: directory)

        _ = try await Commands.run("git", ["config", "--add", "remote.origin.pushurl", "git@github.com:Team/Expected.git"], in: directory)
        try await BuildRunner.verifyPushDestination(project, in: directory)

        _ = try await Commands.run("git", ["config", "--add", "remote.origin.pushurl", "https://github.com/Team/Other.git"], in: directory)
        await assertRejectsPush(project, in: directory)

        _ = try await Commands.run("git", ["config", "--unset-all", "remote.origin.pushurl"], in: directory)
        _ = try await Commands.run("git", ["config", "url.https://github.com/Team/Other.git.pushInsteadOf",
                                          "https://github.com/Team/Expected.git"], in: directory)
        await assertRejectsPush(project, in: directory)
    }

    func testTimeoutStopsCommandAndReturnsAnError() async throws {
        let directory = FileManager.default.temporaryDirectory
        let start = Date()
        do {
            _ = try await Commands.run("/bin/sleep", ["8"], in: directory, timeout: 0.1)
            XCTFail("A command that exceeds its deadline must fail.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("did not respond in time"))
            XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        }
    }

    func testCancellationStopsCommand() async throws {
        let directory = FileManager.default.temporaryDirectory
        let task = Task { try await Commands.run("/bin/sleep", ["8"], in: directory) }
        try await Task.sleep(for: .milliseconds(100))
        let start = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A canceled command must fail.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("canceled"))
            XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        }
    }

    private func assertRejectsPush(_ project: Project, in directory: URL,
                                   file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await BuildRunner.verifyPushDestination(project, in: directory)
            XCTFail("An unconfirmed push destination must fail.", file: file, line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("confirmed GitHub repository"), file: file, line: line)
        }
    }
}
