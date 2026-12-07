import FactoryCore
import XCTest

final class DecisionMapTests: XCTestCase {
    func testRestoringAnAnswerRestoresItsBranchAndRequiredCount() throws {
        var map = DecisionMap()
        var main = Question(title: "Who can access?", reason: "Controls access.", choices: ["Public", "Private"], required: true)
        main.answer = "Private"
        var privateQuestion = Question(title: "Who can invite?", reason: "Controls membership.", choices: [], required: true,
                                       parent: main.id, pathAnswer: "Private")
        privateQuestion.answer = "Owners"
        let publicQuestion = Question(title: "When does the link expire?", reason: "Limits access.", choices: [], required: true,
                                      parent: main.id, pathAnswer: "Public")
        map.questions = [main, privateQuestion, publicQuestion]

        XCTAssertTrue(map.canDraft)
        map.questions[0].answer = "Public"
        XCTAssertEqual(map.activeQuestions.map(\.id), [main.id, publicQuestion.id])
        XCTAssertFalse(map.canDraft)
        XCTAssertEqual(map.unansweredRequired, 1)

        map.questions[0].answer = "Private"
        XCTAssertEqual(map.activeQuestions.last?.answer, "Owners")
        XCTAssertTrue(map.canDraft)
    }

    func testDetachedBranchIsVisibleAsLinkAndCountsInParentDraft() {
        var map = DecisionMap()
        var main = Question(title: "Access?", reason: "Controls access.", choices: [], required: true)
        main.answer = "Private"
        var branch = Question(title: "Who?", reason: "Controls membership.", choices: [], required: true,
                              parent: main.id, pathAnswer: "Private")
        branch.answer = "Owners"
        let leaf = Question(title: "How many?", reason: "Limits seats.", choices: [], required: true,
                            parent: branch.id, pathAnswer: "Owners")
        map.questions = [main, branch, leaf]
        map.detached.insert(branch.id)
        XCTAssertEqual(map.visibleQuestions.map(\.id), [main.id, branch.id])
        XCTAssertEqual(map.activeQuestions.map(\.id), [main.id, branch.id, leaf.id])
        XCTAssertFalse(map.canDraft)
        map.rootQuestion = branch.id
        map.detached.remove(branch.id)
        XCTAssertEqual(map.visibleQuestions.map(\.id), [branch.id, leaf.id])
    }

    func testImportantProposalsRequireConfirmationAndSurviveEncoding() throws {
        let question = UUID()
        var spec = Specification(purpose: "Share files", requirements: [Requirement(text: "Limit access", questions: [question])],
                                 checks: ["Try opening a private file"],
                                 proposals: [Proposal(question: question, answer: "Invited people only", important: true)])
        XCTAssertFalse(spec.canApprove)
        spec.proposals[0].confirmed = true
        spec.approved = true
        let restored = try JSONDecoder().decode(Specification.self, from: JSONEncoder().encode(spec))
        XCTAssertTrue(restored.canApprove)
        XCTAssertTrue(restored.approved)
        XCTAssertTrue(restored.markdown.contains("Invited people only"))
    }

    func testFollowUpRetryInvalidatesApprovedDraftOnActivePath() {
        var map = DecisionMap()
        var parent = Question(title: "Who can access?", reason: "Controls access.", choices: [], required: true)
        parent.answer = "Invited users"
        map.questions = [parent]
        var spec = Specification(purpose: "Share files", requirements: [], checks: [], proposals: [])
        spec.approved = true
        map.draft = spec
        XCTAssertEqual(map.approvedSpecification?.id, spec.id)

        let child = Question(title: "When does access end?", reason: "Limits access.", choices: [], required: true,
                             parent: parent.id, pathAnswer: "Invited users")
        map.addFollowUps([child], to: parent.id, for: "Invited users")

        XCTAssertEqual(map.activeQuestions.map(\.id), [parent.id, child.id])
        XCTAssertEqual(map.draft?.id, spec.id)
        XCTAssertTrue(map.isDraftOutOfDate)
        XCTAssertFalse(map.canDraft)
        XCTAssertNil(map.approvedSpecification)

        map.draft = spec
        XCTAssertNil(map.approvedSpecification, "An older saved approval cannot start a build.")
    }

    func testRetryWithoutNewQuestionsKeepsApproval() {
        var map = DecisionMap()
        var parent = Question(title: "Who can access?", reason: "Controls access.", choices: [], required: true)
        parent.answer = "Invited users"
        map.questions = [parent]
        var spec = Specification(purpose: "Share files", requirements: [], checks: [], proposals: [])
        spec.approved = true
        map.draft = spec

        map.addFollowUps([], to: parent.id, for: "Invited users")

        XCTAssertEqual(map.questions.first?.exploredAnswers, ["Invited users"])
        XCTAssertEqual(map.approvedSpecification?.id, spec.id)
    }

    func testNewStartingIdeaPreservesExistingAnswersAndInvalidatesDraft() throws {
        var map = DecisionMap()
        map.idea = "Original idea"
        map.rootX = 35
        map.rootY = 65
        var existing = Question(title: "Existing question", reason: "", choices: [], required: true)
        existing.answer = "Kept"
        map.questions = [existing]
        var spec = Specification(purpose: "Original idea", requirements: [], checks: [], proposals: [])
        spec.approved = true
        map.draft = spec

        let second = map.addStartingIdea(title: "Another idea", x: 400, y: 300)
        XCTAssertEqual(map.startingIdeas.first, StartingIdea(id: map.id, title: "Original idea", x: 35, y: 65))
        XCTAssertEqual(map.startingIdeas.last?.id, second)
        XCTAssertEqual(map.questions.first?.answer, "Kept")
        XCTAssertEqual(map.draft?.id, spec.id)
        XCTAssertNil(map.approvedSpecification)
        XCTAssertTrue(map.isDraftOutOfDate)
        XCTAssertFalse(map.canDraft)

        let restored = try JSONDecoder().decode(DecisionMap.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(restored.startingIdeas, map.startingIdeas)
        XCTAssertTrue(restored.isDraftOutOfDate)
    }
}
