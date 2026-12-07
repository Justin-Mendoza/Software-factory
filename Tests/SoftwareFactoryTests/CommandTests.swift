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

    func testBuildPushPublishesOnlyTheBuildBranch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let remote = directory.appendingPathComponent("remote.git")
        let checkout = directory.appendingPathComponent("checkout")

        _ = try await Commands.run("git", ["init", "--quiet", "--bare", remote.path], in: directory)
        _ = try await Commands.run("git", ["init", "--quiet", checkout.path], in: directory)
        _ = try await Commands.run("git", ["config", "user.name", "Factory Test"], in: checkout)
        _ = try await Commands.run("git", ["config", "user.email", "factory@example.invalid"], in: checkout)
        _ = try await Commands.run("git", ["commit", "--quiet", "--allow-empty", "-m", "Build"], in: checkout)
        _ = try await Commands.run("git", ["tag", "-a", "local-release", "-m", "Unpublished release"], in: checkout)
        _ = try await Commands.run("git", ["config", "push.followTags", "true"], in: checkout)
        _ = try await Commands.run("git", ["remote", "add", "origin", remote.path], in: checkout)

        try await BuildRunner.pushBranch("factory/test", in: checkout)

        let refs = try await Commands.run("git", ["for-each-ref", "--format=%(refname)"], in: remote)
        XCTAssertEqual(refs, "refs/heads/factory/test")
    }

    func testLatestReviewsSupplyStatusWhenAggregateIsEmpty() throws {
        let json = """
        {"number":1,"url":"https://github.com/team/project/pull/1","state":"OPEN",
         "reviewDecision":"","latestReviews":[{"state":"APPROVED"},{"state":"COMMENTED"}]}
        """
        var pullRequest = try Commands.decode(GitHubPullRequest.self, from: json)
        XCTAssertEqual(pullRequest.reviewStatus, "Review approved")

        pullRequest.latestReviews?.append(.init(state: "CHANGES_REQUESTED"))
        XCTAssertEqual(pullRequest.reviewStatus, "Review requested")

        pullRequest.reviewDecision = "APPROVED"
        XCTAssertEqual(pullRequest.reviewStatus, "Review approved")

        pullRequest.state = "MERGED"
        XCTAssertEqual(pullRequest.reviewStatus, "Merged")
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
