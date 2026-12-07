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
            return AIQuestions(questions: [], branchReady: true)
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
                return AIQuestions(questions: [AIQuestion(title: "Obsolete follow-up", reason: "", choices: [], required: true)],
                                   branchReady: false)
            }
            return AIQuestions(questions: [], branchReady: true)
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

    @MainActor
    func testFollowUpLimitsBroadAndDetailedBranches() async throws {
        let (directory, fixture) = try decisionQueueFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var map = fixture
        let root = AIQuestion(title: "Main", reason: "", choices: [], required: true)
        var detailedRoot = root
        detailedRoot.explicitDetail = true
        map.questions = [root.question(), detailedRoot.question()]
        try saveFixture(map, in: directory)
        var calls = 0
        let workspace = Workspace(directory: directory) { _ in
            calls += 1
            return AIQuestions(questions: [detailedRoot], branchReady: false)
        }

        for (main, expectedLayers) in zip(map.questions, [1, 3]) {
            var current = main
            for remaining in stride(from: expectedLayers, through: 0, by: -1) {
                XCTAssertEqual(current.remainingFollowUpLayers, remaining)
                workspace.answer(current, with: "Answer", in: map.id)
                try await waitForQueue { !workspace.aiBusy }
                if remaining > 0 {
                    let parent = current.id
                    current = try XCTUnwrap(workspace.current?.questions.first { $0.parent == parent })
                } else {
                    XCTAssertFalse(workspace.current?.questions.contains { $0.parent == current.id } ?? true)
                }
            }
        }
        XCTAssertEqual(calls, 4)
    }

    @MainActor
    func testReadyBranchStopsEvenIfTheResponseIncludesAQuestion() async throws {
        let (directory, map) = try decisionQueueFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(directory: directory) { _ in
            AIQuestions(questions: [AIQuestion(title: "Extra detail", reason: "", choices: [], required: true)],
                        branchReady: true)
        }
        workspace.answer(map.questions[0], with: "Enough detail", in: map.id)
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(workspace.current?.questions.count, map.questions.count)
        XCTAssertEqual(workspace.current?.questions[0].exploredAnswers, ["Enough detail"])
    }

    @MainActor
    func testDraftChangesOnlyWhenRequestedAndDiscardsAnOutdatedResponse() async throws {
        let (directory, fixture) = try decisionQueueFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (stream, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        var map = fixture
        var question = Question(title: "Existing question", reason: "", choices: [], required: true,
                                followUpLayersRemaining: 0)
        question.answer = "Original"
        map.questions = [question]
        var originalDraft = Specification(purpose: "Original", requirements: [], checks: [], proposals: [])
        originalDraft.approved = true
        map.draft = originalDraft
        try saveFixture(map, in: directory)
        var calls = 0
        let workspace = Workspace(directory: directory, draftSpecification: { _ in
            calls += 1
            if calls == 1 { for await _ in stream { break } }
            return AIDraft(purpose: "Updated", requirements: [.init(text: "Use the answer", questions: [question.id])],
                           checks: ["Check the result"], proposals: [])
        })

        workspace.answer(question, with: "Changed", in: map.id)
        XCTAssertTrue(workspace.current?.isDraftOutOfDate == true)
        XCTAssertNil(workspace.current?.approvedSpecification)
        XCTAssertEqual(workspace.current?.draft?.id, originalDraft.id)
        XCTAssertTrue(Workspace(directory: directory).current?.isDraftOutOfDate == true)
        XCTAssertEqual(calls, 0)

        workspace.updateDraft(for: map.id)
        try await waitForQueue { calls == 1 }
        workspace.answer(question, with: "Changed again", in: map.id)
        gate.yield(())
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(workspace.current?.draft?.id, originalDraft.id)
        XCTAssertTrue(workspace.current?.isDraftOutOfDate == true)

        workspace.updateDraft(for: map.id)
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(workspace.current?.draft?.purpose, "Updated")
        XCTAssertFalse(workspace.current?.isDraftOutOfDate ?? true)
        XCTAssertNil(workspace.current?.approvedSpecification)
        workspace.approve(map.id)
        XCTAssertNotNil(workspace.current?.approvedSpecification)
    }

    @MainActor
    func testStartingIdeasQueueTheirOwnQuestionsAndShareOneDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (stream, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        var prompts: [String] = []
        var sharedPrompt = ""
        let workspace = Workspace(directory: directory, draftSpecification: { prompt in
            sharedPrompt = prompt
            return AIDraft(purpose: "Both ideas", requirements: [.init(text: "Use both ideas", questions: [])],
                           checks: ["Check both ideas"], proposals: [])
        }, mainQuestionGenerator: { prompt in
            prompts.append(prompt)
            if prompts.count == 1 { for await _ in stream { break } }
            let idea = prompt.contains("Idea: Second idea") ? "Second" : "First"
            return AIQuestions(questions: (1...3).map {
                AIQuestion(title: "\(idea) question \($0)", reason: "", choices: [], required: true)
            }, branchReady: false)
        }, followUpQuestions: { _ in
            AIQuestions(questions: [], branchReady: true)
        })
        let id = try XCTUnwrap(workspace.current?.id)
        workspace.addStartingIdea("First idea", to: id, x: 120, y: 300)
        try await waitForQueue { prompts.count == 1 }
        workspace.addStartingIdea("Second idea", to: id, x: 450, y: 85)
        XCTAssertFalse(workspace.current?.canDraft ?? true)
        XCTAssertEqual(workspace.current?.startingIdeas.map(\.title), ["First idea", "Second idea"])
        XCTAssertEqual(prompts.count, 1)

        gate.yield(())
        try await waitForQueue { !workspace.aiBusy }
        let map = try XCTUnwrap(workspace.current)
        XCTAssertEqual(prompts.count, 2)
        XCTAssertEqual(map.startingIdeas.map(\.x), [120, 450])
        XCTAssertEqual(map.startingIdeas.map(\.y), [300, 85])
        XCTAssertEqual(map.unansweredRequired, 6)
        let second = try XCTUnwrap(map.startingIdeas.last)
        XCTAssertEqual(map.questions.filter { $0.startingIdea == second.id }.count, 3)
        XCTAssertEqual(Workspace(directory: directory).current?.startingIdeas, map.startingIdeas)

        for question in map.activeQuestions { workspace.answer(question, with: "Selected", in: id) }
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertTrue(workspace.current?.canDraft == true)
        workspace.draft(for: id)
        try await waitForQueue { !workspace.aiBusy }
        XCTAssertEqual(workspace.current?.draft?.purpose, "Both ideas")
        XCTAssertTrue(sharedPrompt.contains("First question 1"))
        XCTAssertTrue(sharedPrompt.contains("Second question 1"))
        XCTAssertTrue(sharedPrompt.contains("- First idea"))
        XCTAssertTrue(sharedPrompt.contains("- Second idea"))
    }

    private func saveFixture(_ map: DecisionMap, in directory: URL) throws {
        var data = WorkspaceData()
        data.maps = [map]
        try JSONEncoder().encode(data).write(to: directory.appendingPathComponent("workspace.json"))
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
