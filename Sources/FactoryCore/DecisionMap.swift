import Foundation

public struct Question: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var title: String
    public var reason: String
    public var choices: [String]
    public var required: Bool
    public var parent: UUID?
    public var startingIdea: UUID?
    public var pathAnswer: String?
    public var answer: String?
    public var exploredAnswers: [String] = []
    private var followUpLayersRemaining: Int?

    public var remainingFollowUpLayers: Int {
        followUpLayersRemaining ?? (parent == nil ? 1 : 0)
    }

    public init(title: String, reason: String, choices: [String], required: Bool,
                parent: UUID? = nil, pathAnswer: String? = nil, followUpLayersRemaining: Int? = nil) {
        self.title = title
        self.reason = reason
        self.choices = choices
        self.required = required
        self.parent = parent
        self.pathAnswer = pathAnswer
        self.followUpLayersRemaining = followUpLayersRemaining
    }
}

public struct Proposal: Codable, Equatable {
    public var question: UUID
    public var answer: String
    public var important: Bool
    public var confirmed = false

    public init(question: UUID, answer: String, important: Bool) {
        self.question = question
        self.answer = answer
        self.important = important
    }
}

public struct Requirement: Codable, Equatable {
    public var text: String
    public var questions: [UUID]

    public init(text: String, questions: [UUID]) {
        self.text = text
        self.questions = questions
    }
}

public struct Specification: Codable, Equatable {
    public var id = UUID()
    public var purpose: String
    public var requirements: [Requirement]
    public var checks: [String]
    public var proposals: [Proposal]
    public var approved = false

    public init(purpose: String, requirements: [Requirement], checks: [String], proposals: [Proposal]) {
        self.purpose = purpose
        self.requirements = requirements
        self.checks = checks
        self.proposals = proposals
    }

    public var canApprove: Bool {
        proposals.allSatisfy { !$0.important || $0.confirmed }
    }

    public var markdown: String {
        let requirements = requirements.map { "- \($0.text)" }.joined(separator: "\n")
        let checks = checks.map { "- \($0)" }.joined(separator: "\n")
        let decisions = proposals.map { "- \($0.answer) (Suggested by AI)" }.joined(separator: "\n")
        return "## Purpose\n\n\(purpose)\n\n## Requirements\n\n\(requirements)\n\n## Acceptance checks\n\n\(checks)\n\n## Proposed decisions\n\n\(decisions)"
    }
}

public struct StartingIdea: Codable, Identifiable, Equatable {
    public let id: UUID
    public let title: String
    public let x: Double
    public let y: Double

    public init(id: UUID = UUID(), title: String, x: Double, y: Double) {
        self.id = id
        self.title = title
        self.x = x
        self.y = y
    }
}

public struct DecisionMap: Codable, Identifiable {
    public var id = UUID()
    public var idea = ""
    public var rootX = 0.0
    public var rootY = 0.0
    public var rootQuestion: UUID?
    public var questions: [Question] = []
    public var detached: Set<UUID> = []
    public var draft: Specification?
    private var draftNeedsUpdate: Bool?
    private var additionalIdeas: [StartingIdea]?

    public var startingIdeas: [StartingIdea] {
        var ideas = additionalIdeas ?? []
        if rootQuestion == nil && !idea.isEmpty {
            ideas.insert(StartingIdea(id: id, title: idea, x: rootX, y: rootY), at: 0)
        }
        return ideas
    }

    public var activeQuestions: [Question] {
        mapQuestions(followLinks: true)
    }

    public var visibleQuestions: [Question] {
        mapQuestions(followLinks: false)
    }

    public init() {}

    public mutating func addStartingIdea(title: String, x: Double, y: Double) -> UUID {
        markDraftOutOfDate()
        if rootQuestion == nil && idea.isEmpty {
            idea = title
            rootX = x
            rootY = y
            return id
        }
        let starting = StartingIdea(title: title, x: x, y: y)
        additionalIdeas = (additionalIdeas ?? []) + [starting]
        return starting.id
    }

    public func hasMainQuestions(for startingIdea: UUID) -> Bool {
        let source = startingIdea == id ? nil : startingIdea
        return questions.contains { $0.parent == nil && $0.startingIdea == source }
    }

    private func mapQuestions(followLinks: Bool) -> [Question] {
        let branch = rootQuestion.map { subtree(parent: $0, includeRoot: true, followLinks: followLinks) } ?? []
        return branch + subtree(parent: nil, includeRoot: false, followLinks: followLinks)
    }

    private func subtree(parent: UUID?, includeRoot: Bool, followLinks: Bool) -> [Question] {
        if includeRoot, let root = questions.first(where: { $0.id == parent }) {
            return [root] + subtree(parent: root.id, includeRoot: false, followLinks: followLinks)
        }
        let answer = questions.first { $0.id == parent }?.answer
        return questions.filter { question in
            guard question.parent == parent else { return false }
            if parent == nil { return rootQuestion == nil || question.startingIdea != nil }
            return answer != nil && question.pathAnswer == answer
        }.flatMap { question in
            if !followLinks && detached.contains(question.id) { return [question] }
            return [question] + subtree(parent: question.id, includeRoot: false, followLinks: followLinks)
        }
    }

    public var unansweredRequired: Int {
        activeQuestions.filter { $0.required && $0.answer == nil }.count
    }

    public var canDraft: Bool {
        !activeQuestions.isEmpty && unansweredRequired == 0 &&
            startingIdeas.allSatisfy { hasMainQuestions(for: $0.id) }
    }

    public var isDraftOutOfDate: Bool {
        guard let draft else { return false }
        let unanswered = Set(activeQuestions.filter { $0.answer == nil }.map(\.id))
        return draftNeedsUpdate == true || !canDraft || Set(draft.proposals.map(\.question)) != unanswered
    }

    public var canApproveDraft: Bool {
        draft?.canApprove == true && !isDraftOutOfDate
    }

    public var approvedSpecification: Specification? {
        guard let draft, draft.approved, canApproveDraft else { return nil }
        return draft
    }

    public mutating func markDraftOutOfDate() {
        if draft != nil { draftNeedsUpdate = true }
    }

    public mutating func replaceDraft(with specification: Specification) {
        draft = specification
        draftNeedsUpdate = nil
    }

    public mutating func addFollowUps(_ children: [Question], to parent: UUID, for answer: String) {
        guard let index = questions.firstIndex(where: { $0.id == parent }),
              !questions[index].exploredAnswers.contains(answer) else { return }
        if !children.isEmpty && activeQuestions.contains(where: { $0.id == parent && $0.answer == answer }) {
            markDraftOutOfDate()
        }
        questions[index].exploredAnswers.append(answer)
        questions.append(contentsOf: children)
    }

}

public struct Project: Codable, Equatable {
    public var directory: String
    public var repository: String
    public var base: String

    public init(directory: String, repository: String, base: String) {
        self.directory = directory
        self.repository = repository
        self.base = base
    }
}

public struct Build: Codable, Identifiable {
    public enum Step: String, Codable {
        case prepare, implement, commit, push, pullRequest, testing, complete
    }

    public var id = UUID()
    public var map: UUID
    public var idea: String
    public var specification: Specification
    public var project: Project
    public var codexSettings: CodexSettings?
    public var step = Step.prepare
    public var failure: String?
    public var number: Int?
    public var url: URL?
    public var review = ""
    public var checks: [String] = []
    public var merged = false

    public init(map: UUID, idea: String, specification: Specification, project: Project,
                codexSettings: CodexSettings? = nil) {
        self.map = map
        self.idea = idea
        self.specification = specification
        self.project = project
        self.codexSettings = codexSettings
    }
}
