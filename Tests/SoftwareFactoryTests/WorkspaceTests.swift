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
}
