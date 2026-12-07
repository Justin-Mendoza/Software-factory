import FactoryCore
import XCTest
@testable import SoftwareFactory

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testCodexSettingsPersistAfterReopeningTheWorkspace() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory)
        XCTAssertEqual(workspace.codexSettings, .initial)
        let settings = CodexSettings(model: "other-model", effort: .high)
        workspace.setCodexSettings(settings)
        XCTAssertEqual(Workspace(directory: directory).codexSettings, settings)
    }

    @MainActor
    func testOpeningDetachedQuestionShowsProposalFromParentDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        var parent = Question(title: "Who can access?", reason: "Controls access.", choices: [], required: true)
        parent.answer = "Invited users"
        let child = Question(title: "Does access expire?", reason: "Limits access.", choices: [], required: false,
                             parent: parent.id, pathAnswer: "Invited users")
        let proposal = Proposal(question: child.id, answer: "After 30 days", important: true)
        var map = DecisionMap()
        map.questions = [parent, child]
        map.detached = [child.id]
        map.draft = Specification(purpose: "Share files", requirements: [], checks: [], proposals: [proposal])
        var branch = DecisionMap()
        branch.rootQuestion = child.id
        branch.questions = [child]

        var data = WorkspaceData()
        data.maps = [map, branch]
        try JSONEncoder().encode(data).write(to: directory.appendingPathComponent("workspace.json"))
        let workspace = Workspace(directory: directory)
        workspace.open(map.id, specification: true)
        workspace.reveal(child.id, in: map)

        let openedMap = try XCTUnwrap(workspace.current)
        XCTAssertEqual(openedMap.id, branch.id)
        XCTAssertEqual(workspace.reviewedMap?.id, map.id)
        XCTAssertEqual(workspace.proposal(for: child.id, in: openedMap), proposal)
    }

    @MainActor
    func testQueuedAnswersSaveImmediatelyAndUseLatestChoice() async throws {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        var requests: [String] = []
        let (directory, map) = try decisionQueueFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory) { prompt in
            let answer = prompt.split(separator: "\n").first { $0.hasPrefix("Answer: ") } ?? ""
            requests.append(String(answer))
            if requests.count == 1 {
                for await _ in stream { break }
                throw AppError(message: "Test request failed.")
            }
            return []
        }
        let first = map.questions[0]
        let second = map.questions[1]
        let third = map.questions[2]
        workspace.answer(first, with: "First", in: map.id)
        try await waitForQueue { requests.count == 1 }

        workspace.answer(second, with: "Old second", in: map.id)
        workspace.answer(third, with: "Third", in: map.id)
        workspace.answer(second, with: "New second", in: map.id)
        XCTAssertEqual(workspace.current?.questions.map(\.answer), ["First", "New second", "Third"])
        let reopened = Workspace(directory: directory)
        XCTAssertEqual(reopened.current?.questions.map(\.answer), ["First", "New second", "Third"])
        XCTAssertEqual(requests, ["Answer: First"])

        gate.yield(())
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(requests, ["Answer: First", "Answer: New second", "Answer: Third"])
        XCTAssertEqual(workspace.current?.questions[0].answer, "First")
        XCTAssertTrue(workspace.hasRetry)
        workspace.retryRequest()
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(requests.last, "Answer: First")
        XCTAssertEqual(workspace.current?.questions[0].exploredAnswers, ["First"])
    }

    @MainActor
    func testObsoleteFollowUpDoesNotCreateQuestionsForAReplacedAnswer() async throws {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        var requests = 0
        let (directory, map) = try decisionQueueFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory) { _ in
            requests += 1
            if requests == 1 {
                for await _ in stream { break }
                return [AIQuestion(title: "Obsolete follow-up", reason: "", choices: [], required: true)]
            }
            return []
        }
        let question = map.questions[0]
        workspace.answer(question, with: "Old", in: map.id)
        try await waitForQueue { requests == 1 }
        workspace.answer(question, with: "New", in: map.id)
        gate.yield(())
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(workspace.current?.questions.count, 3)
        XCTAssertEqual(workspace.current?.questions[0].exploredAnswers, ["New"])
    }

    private func decisionQueueFixture() throws -> (URL, DecisionMap) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        var map = DecisionMap()
        map.idea = "Test decisions"
        map.questions = (1...3).map {
            Question(title: "Question \($0)", reason: "Test the queue.", choices: [], required: true)
        }
        var data = WorkspaceData()
        data.maps = [map]
        try JSONEncoder().encode(data).write(to: directory.appendingPathComponent("workspace.json"))
        return (directory, map)
    }

    @MainActor
    private func waitForQueue(_ ready: () -> Bool) async throws {
        for _ in 0..<100 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw AppError(message: "The decision queue did not reach its expected state.")
    }
}
