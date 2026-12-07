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
}
