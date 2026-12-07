import FactoryCore
import SwiftUI

struct WorkspaceData: Codable {
    var maps = [DecisionMap()]
    var builds: [Build] = []
    var project: Project?
    var codexSettings: CodexSettings?
}

// The maps share question IDs. A detached branch has one editable copy of its answers.
@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var data = WorkspaceData()
    @Published var selection: UUID?
    @Published var openedQuestion: UUID?
    @Published private(set) var specificationMap: UUID?
    @Published private(set) var displayedBuild: UUID?
    @Published private(set) var aiBusy = false
    @Published private(set) var running = Set<UUID>()
    @Published var notice: String?
    @Published var storageError: String?
    @Published private(set) var signedIn = false
    @Published private(set) var signingIn = false

    private struct FollowUp: Equatable {
        var question: UUID
        var map: UUID
        var answer: String
    }

    private struct MainQuestionsRequest: Equatable {
        let map: UUID
        let startingIdea: UUID
    }

    @Published private var mainQuestionRequests: [MainQuestionsRequest] = []
    @Published private var activeMainQuestions: MainQuestionsRequest?
    @Published private var followUps: [FollowUp] = []
    @Published private var activeFollowUp: FollowUp?
    private let mainQuestionGenerator: ((String) async throws -> AIQuestions)?
    private let followUpQuestions: ((String) async throws -> AIQuestions)?
    private let draftSpecification: ((String) async throws -> AIDraft)?
    private var retryAI: (() -> Void)?
    private var aiTask: Task<Void, Never>?
    private var buildTasks: [UUID: Task<Void, Never>] = [:]
    private var canSave = true
    private var completionRequests = Set<UUID>()
    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Software Factory", directoryHint: .isDirectory),
         draftSpecification: ((String) async throws -> AIDraft)? = nil,
         mainQuestionGenerator: ((String) async throws -> AIQuestions)? = nil,
         followUpQuestions: ((String) async throws -> AIQuestions)? = nil) {
        self.directory = directory
        self.draftSpecification = draftSpecification
        self.mainQuestionGenerator = mainQuestionGenerator
        self.followUpQuestions = followUpQuestions
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: "workspace.json")
            if FileManager.default.fileExists(atPath: file.path) {
                data = try JSONDecoder().decode(WorkspaceData.self, from: Data(contentsOf: file))
            }
        } catch {
            canSave = false
            storageError = "Cannot open the saved workspace. \(error.localizedDescription)"
        }
        selection = data.maps.first?.id
    }

    var codexSettings: CodexSettings { data.codexSettings ?? .initial }

    func setCodexSettings(_ settings: CodexSettings) {
        data.codexSettings = settings
        save()
    }

    var current: DecisionMap? { data.maps.first { $0.id == selection } }
    var hasRetry: Bool { retryAI != nil }
    var reviewedMap: DecisionMap? { data.maps.first { $0.id == specificationMap } }
    var reviewedBuild: Build? { data.builds.first { $0.id == displayedBuild } }

    func save() {
        guard canSave else { return }
        do {
            let contents = try JSONEncoder().encode(data)
            try contents.write(to: directory.appending(path: "workspace.json"), options: .atomic)
            storageError = nil
        } catch {
            storageError = "Cannot save the workspace. \(error.localizedDescription)"
        }
    }

    func open(_ id: UUID, specification: Bool = false, question: UUID? = nil) {
        selection = id
        openedQuestion = question
        specificationMap = specification ? id : nil
        displayedBuild = nil
    }

    func openBuild(_ build: Build) {
        open(build.map, specification: true)
        displayedBuild = build.id
    }

    func closeSpecification() {
        specificationMap = nil
        displayedBuild = nil
    }

    func newMap() {
        let map = DecisionMap()
        data.maps.append(map)
        open(map.id)
        save()
    }

    func addStartingIdea(_ idea: String, to map: UUID, x: Double, y: Double) {
        let title = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = index(of: map), !title.isEmpty else { return }
        let id = data.maps[index].addStartingIdea(title: title, x: x, y: y)
        save()
        mainQuestions(for: map, startingIdea: id)
    }

    private func index(of id: UUID) -> Int? { data.maps.firstIndex { $0.id == id } }

    func closeNotice() {
        retryAI = nil
        notice = nil
    }

    func retryRequest() {
        let request = retryAI
        closeNotice()
        request?()
    }

    func refreshLogin() async {
        do {
            signedIn = try await Commands.isSignedInWithChatGPT(in: directory)
        } catch {
            signedIn = false
        }
    }

    func signIn() {
        guard !signingIn else { return }
        signingIn = true
        Task {
            defer { signingIn = false }
            do {
                _ = try await Commands.run("codex", ["login"], in: directory)
                await refreshLogin()
                if !signedIn { notice = "Sign in with ChatGPT to use Codex." }
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    private func ask<T: CodexResponse>(_ type: T.Type, prompt: String) async throws -> T {
        let id = UUID()
        let output = directory.appending(path: "answer-\(id).json")
        let schema = directory.appending(path: "schema-\(id).json")
        defer {
            try? FileManager.default.removeItem(at: output)
            try? FileManager.default.removeItem(at: schema)
        }
        guard try await Commands.isSignedInWithChatGPT(in: directory) else {
            throw AppError(message: "Sign in with ChatGPT to use Codex.")
        }
        try T.schema.write(to: schema, atomically: true, encoding: .utf8)
        _ = try await Commands.run(
            "codex", ["exec"] + codexSettings.arguments +
                ["--sandbox", "read-only", "--ephemeral", "--skip-git-repo-check",
                 "--output-schema", schema.path, "--output-last-message", output.path, "-"], in: directory,
            input: "Use the supplied JSON schema. Do not edit files.\n" + prompt,
            timeout: 120
        )
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: output))
        } catch {
            throw AppError(message: "Codex returned a response the app could not read.")
        }
    }

    private func request(clearNotice: Bool = true, retry: @escaping () -> Void,
                         action: @escaping () async throws -> Void) {
        guard !aiBusy else { return }
        aiBusy = true
        if clearNotice { closeNotice() }
        aiTask = Task {
            defer {
                aiTask = nil
                aiBusy = false
                activeFollowUp = nil
                activeMainQuestions = nil
                processQueuedRequests()
            }
            do {
                try await action()
            } catch {
                if !Task.isCancelled, clearNotice { await refreshLogin() }
                notice = error.localizedDescription
                retryAI = retry
            }
        }
    }

    func cancelRequest() {
        aiTask?.cancel()
    }

    private let questionShape = """
    Each question must have title and reason strings, a choices array of strings, and a required boolean.
    Mark only questions the developer must answer before drafting as required. Explain why each matters.
    """

    func mainQuestions(for id: UUID, startingIdea: UUID) {
        let next = MainQuestionsRequest(map: id, startingIdea: startingIdea)
        guard activeMainQuestions != next, !mainQuestionRequests.contains(next) else { return }
        mainQuestionRequests.append(next)
        processQueuedRequests()
    }

    func mainQuestionsPending(for id: UUID, startingIdea: UUID) -> Bool {
        let request = MainQuestionsRequest(map: id, startingIdea: startingIdea)
        return activeMainQuestions == request || mainQuestionRequests.contains(request)
    }

    private func generateMainQuestions(_ next: MainQuestionsRequest, idea: StartingIdea, at index: Int) async throws {
        let prompt = """
        Generate three to five main questions. Keep broad ideas at the level needed to draft an implementable spec.
        Set explicitDetail to true for a branch only if the user's idea explicitly asks for details on that branch,
        such as exact settings, edge cases, algorithms, or low-level behavior. Set branchReady to false.
        \(questionShape)
        Idea: \(idea.title)
        """
        let response: AIQuestions
        if let mainQuestionGenerator {
            response = try await mainQuestionGenerator(prompt)
        } else {
            response = try await ask(AIQuestions.self, prompt: prompt)
        }
        try Task.checkCancellation()
        guard (3...5).contains(response.questions.count) else {
            throw AppError(message: "Codex did not return three to five main questions.")
        }
        let source = next.startingIdea == next.map ? nil : next.startingIdea
        let questions = response.questions.map { response in
            var question = response.question()
            question.startingIdea = source
            return question
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
            data.maps[index].questions.append(contentsOf: questions)
        }
        save()
    }

    func answer(_ question: Question, with value: String, in id: UUID) {
        let answer = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, let current = savedQuestion(question.id, in: id),
              current.answer != answer else { return }
        let affected = affectedDrafts(for: question.id)
        withAnimation(.spring(response: 0.44, dampingFraction: 0.84)) {
            for map in data.maps.indices {
                guard let position = data.maps[map].questions.firstIndex(where: { $0.id == question.id }) else { continue }
                data.maps[map].questions[position].answer = answer
                if affected.contains(data.maps[map].id) { data.maps[map].markDraftOutOfDate() }
            }
        }
        save()
        if current.remainingFollowUpLayers == 0 || current.exploredAnswers.contains(answer) {
            followUps.removeAll { $0.question == question.id }
            processQueuedRequests()
        } else {
            enqueue(FollowUp(question: question.id, map: id, answer: answer))
        }
    }

    private func savedQuestion(_ id: UUID, in map: UUID) -> Question? {
        data.maps.first { $0.id == map }?.questions.first { $0.id == id }
    }

    private func affectedDrafts(for question: UUID) -> [UUID] {
        data.maps.filter { map in
            map.draft != nil && map.activeQuestions.contains { $0.id == question }
        }.map(\.id)
    }

    func followUpStatus(for question: Question) -> String? {
        guard let answer = question.answer else { return nil }
        if activeFollowUp?.question == question.id && activeFollowUp?.answer == answer { return "Loading follow-up questions…" }
        if followUps.contains(where: { $0.question == question.id && $0.answer == answer }) { return "Follow-up queued" }
        return nil
    }

    func retryFollowUp(_ question: Question, in map: UUID) {
        guard let saved = savedQuestion(question.id, in: map), let answer = saved.answer,
              saved.remainingFollowUpLayers > 0, !saved.exploredAnswers.contains(answer) else { return }
        enqueue(FollowUp(question: question.id, map: map, answer: answer))
    }

    private func enqueue(_ next: FollowUp) {
        guard let saved = savedQuestion(next.question, in: next.map), saved.answer == next.answer,
              saved.remainingFollowUpLayers > 0, !saved.exploredAnswers.contains(next.answer) else { return }
        if let index = followUps.firstIndex(where: { $0.question == next.question }) {
            followUps[index] = next
        } else if activeFollowUp?.question != next.question || activeFollowUp?.answer != next.answer {
            followUps.append(next)
        }
        processQueuedRequests()
    }

    private func processQueuedRequests() {
        guard !aiBusy else { return }
        while !followUps.isEmpty {
            let next = followUps.removeFirst()
            guard let map = data.maps.first(where: { $0.id == next.map }),
                  let node = savedQuestion(next.question, in: next.map), node.answer == next.answer,
                  node.remainingFollowUpLayers > 0, !node.exploredAnswers.contains(next.answer) else { continue }
            activeFollowUp = next
            request(clearNotice: false, retry: { [weak self] in self?.enqueue(next) }) {
                do {
                    try await self.generateFollowUp(next, for: node, in: map)
                } catch {
                    if self.savedQuestion(next.question, in: next.map)?.answer == next.answer { throw error }
                }
            }
            return
        }
        while !mainQuestionRequests.isEmpty {
            let next = mainQuestionRequests.removeFirst()
            guard let index = index(of: next.map), !data.maps[index].hasMainQuestions(for: next.startingIdea),
                  let idea = data.maps[index].startingIdeas.first(where: { $0.id == next.startingIdea }) else { continue }
            activeMainQuestions = next
            request(clearNotice: false, retry: { [weak self] in
                self?.mainQuestions(for: next.map, startingIdea: next.startingIdea)
            }) {
                try await self.generateMainQuestions(next, idea: idea, at: index)
            }
            return
        }
    }

    private func generateFollowUp(_ next: FollowUp, for node: Question, in map: DecisionMap) async throws {
        let original = data.maps.first { candidate in
            candidate.rootQuestion == nil && candidate.questions.contains { $0.id == next.question }
        } ?? map
        let root = originalQuestion(startingFrom: node, in: original)
        let sourceID = root.startingIdea ?? original.id
        let sourceIdea = original.startingIdeas.first { $0.id == sourceID }?.title ?? original.idea
        let decisions = original.activeQuestions.map { question in
            "\(question.title) — \(question.answer ?? "Open")"
        }.joined(separator: "\n")
        let prompt = """
        Decide if this branch has enough information to draft the specification.
        Use a follow-up only when different answers would change what gets built or how it is tested.
        If there is no such gap, set branchReady to true and return an empty questions array.
        Otherwise set branchReady to false and ask at most two questions about the most important gaps.
        Keep broad ideas broad. Explore low-level details only when the original idea asked about those details.
        Avoid repeating questions. Set explicitDetail to false for these follow-up questions.
        \(questionShape)
        Original idea for this branch: \(sourceIdea)
        Question: \(node.title)
        Answer: \(next.answer)
        Questions and answers on active paths:
        \(decisions)
        """
        let response: AIQuestions
        if let followUpQuestions {
            response = try await followUpQuestions(prompt)
        } else {
            response = try await ask(AIQuestions.self, prompt: prompt)
        }
        try Task.checkCancellation()
        guard savedQuestion(next.question, in: next.map)?.answer == next.answer else { return }
        let questions = response.branchReady ? [] : response.questions
        guard questions.count <= 2 else {
            throw AppError(message: "Codex returned more than two follow-up questions.")
        }
        let children = questions.map { $0.question(parent: node, answer: next.answer) }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
            for map in data.maps.indices {
                data.maps[map].addFollowUps(children, to: next.question, for: next.answer)
            }
        }
        save()
    }

    private func originalQuestion(startingFrom question: Question, in map: DecisionMap) -> Question {
        var root = question
        var seen: Set<UUID> = [root.id]
        while let parent = root.parent, seen.insert(parent).inserted,
              let next = map.questions.first(where: { $0.id == parent }) {
            root = next
        }
        return root
    }

    func draft(for id: UUID) {
        guard current?.id == id else { return }
        specificationMap = id
        displayedBuild = nil
        if current?.draft == nil { updateDraft(for: id) }
    }

    func updateDraft(for id: UUID) {
        guard let index = index(of: id), data.maps[index].canDraft,
              data.maps[index].draft == nil || data.maps[index].isDraftOutOfDate else { return }
        let map = data.maps[index]
        request(retry: { [weak self] in self?.updateDraft(for: id) }) {
            let topics = map.startingIdeas.map { "- " + $0.title }.joined(separator: "\n")
            let decisions = map.activeQuestions.map { question in
                let root = self.originalQuestion(startingFrom: question, in: map)
                let source = map.startingIdeas.first { $0.id == (root.startingIdea ?? map.id) }?.title ?? map.idea
                return DraftDecision(question: question, startingIdea: source)
            }
            let context = String(decoding: try JSONEncoder().encode(decisions), as: UTF8.self)
            let prompt = """
            Draft one shared specification for this map: \(map.idea)
            Starting ideas:
            \(topics)
            Use only these decisions on active paths: \(context)
            Return an object with purpose (string), requirements (array of objects with text and questions,
            an array of related question UUIDs), checks (array of strings), and proposals (array of objects
            with question UUID, answer string and important boolean).
            Include one proposal per unanswered question and none for answered questions.
            Mark it important if it affects access, data, cost, or core behavior.
            """
            let result: AIDraft
            if let draftSpecification = self.draftSpecification {
                result = try await draftSpecification(prompt)
            } else {
                result = try await self.ask(AIDraft.self, prompt: prompt)
            }
            try Task.checkCancellation()
            guard self.data.maps[index].startingIdeas == map.startingIdeas,
                  self.data.maps[index].activeQuestions == map.activeQuestions else {
                self.notice = "Answers changed while Codex was drafting. Select Draft spec or Update draft to use the new answers."
                return
            }
            self.data.maps[index].replaceDraft(with: try result.specification(for: map.activeQuestions))
            self.save()
        }
    }

    func confirm(_ question: UUID, in id: UUID) {
        guard let map = index(of: id), !data.maps[map].isDraftOutOfDate,
              let proposal = data.maps[map].draft?.proposals.firstIndex(where: { $0.question == question }) else { return }
        data.maps[map].draft?.proposals[proposal].confirmed = true
        save()
    }

    func approve(_ id: UUID) {
        guard !aiBusy, let index = index(of: id), data.maps[index].canApproveDraft else { return }
        data.maps[index].draft?.approved = true
        save()
    }

    func detach(_ question: Question, from id: UUID) {
        guard !aiBusy, let index = index(of: id), question.parent != nil,
              question.id != data.maps[index].rootQuestion,
              !data.maps[index].detached.contains(question.id) else { return }
        let ids = Set(descendants(of: question.id, in: data.maps[index].questions))
        var map = DecisionMap()
        map.idea = question.title
        map.rootQuestion = question.id
        map.questions = data.maps[index].questions.filter { ids.contains($0.id) }
        map.detached = data.maps[index].detached.intersection(ids)
        data.maps[index].detached.insert(question.id)
        data.maps.append(map)
        openedQuestion = nil
        save()
    }

    private func descendants(of id: UUID, in questions: [Question]) -> [UUID] {
        [id] + questions.filter { $0.parent == id }.flatMap { descendants(of: $0.id, in: questions) }
    }

    func followLink(_ question: UUID) {
        guard let map = data.maps.first(where: { $0.rootQuestion == question }) else { return }
        selection = map.id
        openedQuestion = nil
    }

    func proposal(for question: UUID, in map: DecisionMap) -> Proposal? {
        let reviewed = reviewedBuild == nil && reviewedMap?.isDraftOutOfDate == false ? reviewedMap?.draft : nil
        let current = map.isDraftOutOfDate ? nil : map.draft
        return reviewed?.proposals.first { $0.question == question }
            ?? current?.proposals.first { $0.question == question }
    }

    func returnToParent(of question: UUID) {
        let parents = data.maps.filter { $0.detached.contains(question) }
        let visibleParent = parents.first { $0.visibleQuestions.contains { $0.id == question } }
        guard let map = visibleParent ?? parents.last else { return }
        selection = map.id
        openedQuestion = nil
    }

    func reveal(_ question: UUID, in map: DecisionMap) {
        if map.visibleQuestions.contains(where: { $0.id == question }), !map.detached.contains(question) {
            selection = map.id
            openedQuestion = question
        } else if let owner = data.maps.first(where: { candidate in
            !candidate.detached.contains(question) && candidate.visibleQuestions.contains { $0.id == question }
        }) {
            selection = owner.id
            openedQuestion = question
        }
    }

    func setProject(_ project: Project) {
        data.project = project
        save()
    }

    func start(map id: UUID) {
        guard !aiBusy, let map = data.maps.first(where: { $0.id == id }),
              let spec = map.approvedSpecification, let project = data.project,
              !data.builds.contains(where: { $0.specification.id == spec.id }) else { return }
        let build = Build(map: id, idea: map.idea, specification: spec, project: project,
                          codexSettings: codexSettings)
        data.builds.append(build)
        save()
        run(build.id)
    }

    func updateBuild(_ build: Build) {
        guard let index = data.builds.firstIndex(where: { $0.id == build.id }) else { return }
        data.builds[index] = build
        save()
    }

    func run(_ id: UUID) {
        guard let build = data.builds.first(where: { $0.id == id }),
              build.step != .testing, build.step != .complete, running.insert(id).inserted else { return }
        buildTasks[id] = Task {
            defer {
                buildTasks[id] = nil
                running.remove(id)
            }
            await BuildRunner(directory: directory).advance(build, update: updateBuild)
        }
    }

    func canRetryWithCurrentSettings(_ build: Build) -> Bool {
        build.step == .implement && build.failure != nil && !running.contains(build.id)
            && (build.codexSettings ?? .cliDefaults) != codexSettings
    }

    func retryWithCurrentSettings(_ id: UUID) {
        guard var build = data.builds.first(where: { $0.id == id }),
              canRetryWithCurrentSettings(build) else { return }
        build.codexSettings = codexSettings
        updateBuild(build)
        run(id)
    }

    func cancelBuild(_ id: UUID) {
        buildTasks[id]?.cancel()
    }

    func refresh(_ id: UUID, complete: Bool = false) {
        guard var build = data.builds.first(where: { $0.id == id }), build.step == .testing else { return }
        if complete { completionRequests.insert(id) }
        guard running.insert(id).inserted else { return }
        Task {
            defer { running.remove(id) }
            do {
                build = try await BuildRunner(directory: directory).refresh(build)
                if completionRequests.remove(id) != nil {
                    if build.merged {
                        build.step = .complete
                    } else {
                        notice = "GitHub must confirm the merge before you can complete this card."
                    }
                }
            } catch {
                completionRequests.remove(id)
                build.failure = error.localizedDescription
            }
            updateBuild(build)
        }
    }
}

private struct DraftDecision: Encodable {
    let id: UUID
    let title: String
    let reason: String
    let choices: [String]
    let answer: String?
    let startingIdea: String

    init(question: Question, startingIdea: String) {
        self.startingIdea = startingIdea
        id = question.id
        title = question.title
        reason = question.reason
        choices = question.choices
        answer = question.answer
    }
}
