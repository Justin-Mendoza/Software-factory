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

    @Published private var followUps: [FollowUp] = []
    @Published private var activeFollowUp: FollowUp?
    private var draftRevisions = Set<UUID>()
    private let followUpQuestions: ((String) async throws -> [AIQuestion])?
    private var retryAI: (() -> Void)?
    private var aiTask: Task<Void, Never>?
    private var buildTasks: [UUID: Task<Void, Never>] = [:]
    private var canSave = true
    private var completionRequests = Set<UUID>()
    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Software Factory", directoryHint: .isDirectory),
         followUpQuestions: ((String) async throws -> [AIQuestion])? = nil) {
        self.directory = directory
        self.followUpQuestions = followUpQuestions
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: "workspace.json")
            if FileManager.default.fileExists(atPath: file.path) {
                data = try JSONDecoder().decode(WorkspaceData.self, from: Data(contentsOf: file))
                for index in data.maps.indices {
                    if let draft = data.maps[index].draft, !data.maps[index].isCurrent(draft) {
                        data.maps[index].draft = nil
                    }
                }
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

    func placeRoot(on id: UUID, x: Double, y: Double) {
        guard let index = index(of: id), data.maps[index].idea.isEmpty else { return }
        data.maps[index].rootX = x
        data.maps[index].rootY = y
        save()
    }

    func changeIdea(on id: UUID, to idea: String) {
        let title = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = index(of: id), data.maps[index].idea.isEmpty, !title.isEmpty else { return }
        data.maps[index].idea = title
        save()
        mainQuestions(for: id)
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
                processFollowUps()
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

    func mainQuestions(for id: UUID) {
        guard let index = index(of: id), data.maps[index].questions.isEmpty else { return }
        let idea = data.maps[index].idea
        request(retry: { [weak self] in self?.mainQuestions(for: id) }) {
            let response = try await self.ask(
                AIQuestions.self, prompt: "Generate three to five main questions for this idea. \(self.questionShape)\nIdea: \(idea)"
            )
            let questions = response.questions
            guard (3...5).contains(questions.count) else {
                throw AppError(message: "Codex did not return three to five main questions.")
            }
            self.data.maps[index].questions = questions.map { $0.question() }
            self.save()
        }
    }

    func answer(_ question: Question, with value: String, in id: UUID) {
        let answer = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, let current = savedQuestion(question.id, in: id),
              current.answer != answer else { return }
        let affected = affectedDrafts(for: question.id)
        draftRevisions.formUnion(affected)
        withAnimation(.spring(response: 0.44, dampingFraction: 0.84)) {
            for map in data.maps.indices {
                guard let position = data.maps[map].questions.firstIndex(where: { $0.id == question.id }) else { continue }
                data.maps[map].questions[position].answer = answer
                if affected.contains(data.maps[map].id) { data.maps[map].draft = nil }
            }
        }
        save()
        if current.exploredAnswers.contains(answer) {
            followUps.removeAll { $0.question == question.id }
            processFollowUps()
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
              !saved.exploredAnswers.contains(answer) else { return }
        enqueue(FollowUp(question: question.id, map: map, answer: answer))
    }

    private func enqueue(_ next: FollowUp) {
        guard let saved = savedQuestion(next.question, in: next.map), saved.answer == next.answer,
              !saved.exploredAnswers.contains(next.answer) else { return }
        if let index = followUps.firstIndex(where: { $0.question == next.question }) {
            followUps[index] = next
        } else if activeFollowUp?.question != next.question || activeFollowUp?.answer != next.answer {
            followUps.append(next)
        }
        processFollowUps()
    }

    private func processFollowUps() {
        guard !aiBusy else { return }
        while !followUps.isEmpty {
            let next = followUps.removeFirst()
            guard let map = data.maps.first(where: { $0.id == next.map }),
                  let node = savedQuestion(next.question, in: next.map), node.answer == next.answer,
                  !node.exploredAnswers.contains(next.answer) else { continue }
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
        let revisions = data.maps.filter { draftRevisions.contains($0.id) && $0.canDraft }.map(\.id)
        draftRevisions.subtract(revisions)
        reviseDrafts(revisions, clearNotice: false)
    }

    private func generateFollowUp(_ next: FollowUp, for node: Question, in map: DecisionMap) async throws {
        let prompt = """
        Generate zero to two useful follow-up questions.
        Use an empty questions array if this decision needs no follow-up. Avoid repeating questions.
        \(questionShape)
        Idea: \(map.idea)
        Question: \(node.title)
        Answer: \(next.answer)
        Existing questions: \(map.activeQuestions.map(\.title).joined(separator: " | "))
        """
        let questions: [AIQuestion]
        if let followUpQuestions {
            questions = try await followUpQuestions(prompt)
        } else {
            questions = try await ask(AIQuestions.self, prompt: prompt).questions
        }
        try Task.checkCancellation()
        guard savedQuestion(next.question, in: next.map)?.answer == next.answer else { return }
        guard questions.count <= 2 else {
            throw AppError(message: "Codex returned more than two follow-up questions.")
        }
        let children = questions.map { $0.question(parent: next.question, answer: next.answer) }
        if !children.isEmpty { draftRevisions.formUnion(affectedDrafts(for: next.question)) }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
            for map in data.maps.indices {
                data.maps[map].addFollowUps(children, to: next.question, for: next.answer)
            }
        }
        save()
    }

    func draft(for id: UUID) {
        guard current?.id == id else { return }
        specificationMap = id
        displayedBuild = nil
        reviseDrafts([id])
    }

    private func reviseDrafts(_ ids: [UUID], clearNotice: Bool = true) {
        guard !ids.isEmpty else { return }
        request(clearNotice: clearNotice, retry: { [weak self] in self?.reviseDrafts(ids) }) {
            try await self.generateDrafts(ids)
        }
    }

    private func generateDrafts(_ ids: [UUID]) async throws {
        for id in ids {
            guard let index = index(of: id), data.maps[index].canDraft, data.maps[index].draft == nil else { continue }
            let map = data.maps[index]
            let decisions = map.activeQuestions.map { DraftDecision(question: $0) }
            let context = String(decoding: try JSONEncoder().encode(decisions), as: UTF8.self)
            let prompt = """
            Draft a specification for this idea: \(map.idea)
            Use only these decisions on active paths: \(context)
            Return an object with purpose (string), requirements (array of objects with text and questions,
            an array of related question UUIDs), checks (array of strings), and proposals (array of objects
            with question UUID, answer string and important boolean).
            Include one proposal per unanswered question and none for answered questions.
            Mark it important if it affects access, data, cost, or core behavior.
            """
            let result = try await ask(AIDraft.self, prompt: prompt)
            guard data.maps[index].activeQuestions == map.activeQuestions else {
                draftRevisions.insert(id)
                continue
            }
            data.maps[index].draft = try result.specification(for: map.activeQuestions)
            save()
        }
    }

    func confirm(_ question: UUID, in id: UUID) {
        guard let map = index(of: id),
              let proposal = data.maps[map].draft?.proposals.firstIndex(where: { $0.question == question }) else { return }
        data.maps[map].draft?.proposals[proposal].confirmed = true
        save()
    }

    func approve(_ id: UUID) {
        guard !aiBusy, let index = index(of: id), data.maps[index].canDraft,
              data.maps[index].draft?.canApprove == true else { return }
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
        let reviewed = reviewedBuild == nil ? reviewedMap?.draft : nil
        return reviewed?.proposals.first { $0.question == question }
            ?? map.draft?.proposals.first { $0.question == question }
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

    init(question: Question) {
        id = question.id
        title = question.title
        reason = question.reason
        choices = question.choices
        answer = question.answer
    }
}
