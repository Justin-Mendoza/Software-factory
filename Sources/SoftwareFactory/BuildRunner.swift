import FactoryCore
import Foundation

struct BuildRunner {
    let directory: URL

    struct Repository: Decodable {
        struct Branch: Decodable { var name: String }
        var nameWithOwner: String
        var defaultBranchRef: Branch
    }

    static func inspect(_ directory: URL) async throws -> Project {
        let directoryPath = try await Commands.run("git", ["rev-parse", "--show-toplevel"], in: directory)
        let raw = try await Commands.run("git", ["remote", "get-url", "origin"], in: directory)
        let name = try repositoryName(from: raw)
        let metadata = try await Commands.run(
            "gh", ["repo", "view", name, "--json", "nameWithOwner,defaultBranchRef"], in: directory
        )
        let repository = try Commands.decode(Repository.self, from: metadata)
        return Project(directory: directoryPath, repository: repository.nameWithOwner, base: repository.defaultBranchRef.name)
    }

    static func repositoryName(from raw: String) throws -> String {
        let remote = raw.hasPrefix("git@github.com:") ? "ssh://git@github.com/" + String(raw.dropFirst(15)) : raw
        guard let url = URL(string: remote), url.host?.lowercased() == "github.com",
              let scheme = url.scheme, ["https", "ssh"].contains(scheme) else {
            throw AppError(message: "Set origin to a github.com repository.")
        }
        var name = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
        guard name.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil else {
            throw AppError(message: "Select a repository with an owner and repository name.")
        }
        return name
    }

    static func verifyPushDestination(_ project: Project, in worktree: URL) async throws {
        let output = try await Commands.run("git", ["remote", "get-url", "--push", "--all", "origin"], in: worktree)
        let destinations = output.split(whereSeparator: \.isNewline)
        guard !destinations.isEmpty,
              destinations.allSatisfy({ destination in
                  guard let name = try? repositoryName(from: String(destination)) else { return false }
                  return name.caseInsensitiveCompare(project.repository) == .orderedSame
              }) else {
            throw AppError(message: "Git origin has a push destination other than the confirmed GitHub repository.")
        }
    }

    static func verify(_ project: Project) async throws {
        let repository = URL(fileURLWithPath: project.directory, isDirectory: true)
        _ = try await Commands.run("git", ["check-ref-format", "refs/heads/\(project.base)"], in: repository)
        let result = try await Commands.run(
            "git", ["ls-remote", "--exit-code", "origin", "refs/heads/\(project.base)"], in: repository
        )
        guard !result.isEmpty else { throw AppError(message: "The target branch does not exist on GitHub.") }
        try await verifyPushDestination(project, in: repository)
    }

    static func pushBranch(_ branch: String, in worktree: URL) async throws {
        _ = try await Commands.run("git", [
            "push", "--no-follow-tags", "--recurse-submodules=no", "origin", "HEAD:refs/heads/\(branch)"
        ], in: worktree)
    }

    @MainActor
    func advance(_ original: Build, update: (Build) -> Void) async {
        var build = original
        build.failure = nil
        update(build)
        let source = URL(fileURLWithPath: build.project.directory, isDirectory: true)
        let folder = directory.appending(path: "Builds/\(build.id.uuidString)", directoryHint: .isDirectory)
        let worktree = folder.appending(path: "worktree", directoryHint: .isDirectory)
        let spec = folder.appending(path: "SPEC.md")
        let branch = "factory/\(build.id.uuidString.lowercased())"
        let baseRef = "refs/heads/\(build.project.base)"
        let runRef = "refs/software-factory/\(build.id.uuidString.lowercased())"
        let base = folder.appending(path: "base")
        let repo = "github.com/\(build.project.repository)"
        do {
            guard build.specification.approved else { throw AppError(message: "Approve the specification before starting a build.") }
            if build.step == .prepare {
                let project = try await Self.inspect(source)
                guard project.repository == build.project.repository else {
                    throw AppError(message: "The GitHub repository changed. Check the project configuration.")
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try build.specification.markdown.write(to: spec, atomically: true, encoding: .utf8)
                if !FileManager.default.fileExists(atPath: worktree.path) {
                    let branches = try await Commands.run("git", ["branch", "--list", branch], in: source)
                    if branches.isEmpty {
                        _ = try await Commands.run("git", ["fetch", "--no-write-fetch-head", "origin", "+\(baseRef):\(runRef)"], in: source)
                        let commit = try await Commands.run("git", ["rev-parse", runRef], in: source)
                        try commit.write(to: base, atomically: true, encoding: .utf8)
                        _ = try await Commands.run("git", ["worktree", "add", "-b", branch, worktree.path, commit], in: source)
                    } else {
                        _ = try await Commands.run("git", ["worktree", "add", worktree.path, branch], in: source)
                    }
                }
                build.step = .implement
                update(build)
            }
            if build.step == .implement || build.step == .commit || build.step == .push {
                let actual = try await Commands.run("git", ["branch", "--show-current"], in: worktree)
                guard actual == branch else { throw AppError(message: "The build working directory is on a different branch.") }
            }
            if build.step == .implement {
                guard try await Commands.isSignedInWithChatGPT(in: worktree) else {
                    throw AppError(message: "Sign in with ChatGPT to start Codex.")
                }
                let prompt = """
                Implement the approved specification below in this Git working directory. Run its acceptance checks.
                Leave the changes in this working directory. Do not push or open a pull request.
                \(build.specification.markdown)
                """
                let settings = build.codexSettings ?? .cliDefaults
                _ = try await Commands.run(
                    "codex", ["exec"] + settings.arguments + ["--sandbox", "workspace-write", "-"],
                    in: worktree, input: prompt
                )
                build.step = .commit
                update(build)
            }
            if build.step == .commit {
                let status = try await Commands.run("git", ["status", "--porcelain"], in: worktree)
                if !status.isEmpty {
                    _ = try await Commands.run("git", ["add", "--all"], in: worktree)
                    _ = try await Commands.run("git", ["commit", "-m", "Implement approved specification"], in: worktree)
                }
                let originalCommit = try String(contentsOf: base, encoding: .utf8)
                let head = try await Commands.run("git", ["rev-parse", "HEAD"], in: worktree)
                guard originalCommit != head else {
                    build.step = .implement
                    throw AppError(message: "Codex finished without a code change. Retry the implementation.")
                }
                build.step = .push
                update(build)
            }
            if build.step == .push {
                let project = try await Self.inspect(source)
                guard project.repository == build.project.repository else {
                    throw AppError(message: "The GitHub repository changed. Check the project configuration.")
                }
                try await Self.verifyPushDestination(build.project, in: worktree)
                try await Self.pushBranch(branch, in: worktree)
                build.step = .pullRequest
                update(build)
            }
            if build.step == .pullRequest {
                let list = ["pr", "list", "-R", repo, "--head", branch, "--base", build.project.base,
                            "--state", "all", "--json", GitHubPullRequest.fields]
                var found = try await Commands.decode(
                    [GitHubPullRequest].self, from: Commands.run("gh", list, in: directory)
                )
                if found.isEmpty {
                    let title = String(build.idea.prefix(100))
                    let arguments = ["pr", "create", "-R", repo, "--base", build.project.base,
                                     "--head", branch, "--title", title, "--body-file", spec.path]
                    _ = try await Commands.run("gh", arguments, in: directory)
                    found = try await Commands.decode(
                        [GitHubPullRequest].self, from: Commands.run("gh", list, in: directory)
                    )
                }
                guard let pullRequest = found.first else { throw AppError(message: "GitHub has not confirmed the pull request.") }
                apply(pullRequest, to: &build)
                build.step = .testing
                update(build)
            }
        } catch {
            build.failure = error.localizedDescription
            update(build)
        }
    }

    func refresh(_ original: Build) async throws -> Build {
        var build = original
        guard let number = build.number else { throw AppError(message: "This build has no pull request number.") }
        let output = try await Commands.run("gh", [
            "pr", "view", String(number), "-R", "github.com/\(build.project.repository)",
            "--json", GitHubPullRequest.fields
        ], in: directory)
        apply(try Commands.decode(GitHubPullRequest.self, from: output), to: &build)
        build.failure = nil
        return build
    }

    private func apply(_ pullRequest: GitHubPullRequest, to build: inout Build) {
        build.number = pullRequest.number
        build.url = pullRequest.url
        build.merged = pullRequest.state == "MERGED"
        build.review = pullRequest.reviewStatus
        build.checks = (pullRequest.statusCheckRollup ?? []).map(\.display)
    }
}
