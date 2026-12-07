import FactoryCore
import Foundation

struct AppError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum Commands {
    static func run(_ tool: String, _ arguments: [String], in directory: URL,
                    input: String? = nil, includeStandardError: Bool = false) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("factory-command-\(UUID())")
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: scratch) }
            let stdout = scratch.appendingPathComponent("stdout")
            let stderr = scratch.appendingPathComponent("stderr")
            let stdin = scratch.appendingPathComponent("stdin")
            try Data().write(to: stdout)
            try Data().write(to: stderr)
            let outputFile = try FileHandle(forWritingTo: stdout)
            defer { try? outputFile.close() }
            let errorFile = try FileHandle(forWritingTo: stderr)
            defer { try? errorFile.close() }
            var environment = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let extra = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.npm-global/bin:/usr/bin:/bin"
            environment["PATH"] = [environment["PATH"], extra].compactMap { $0 }.joined(separator: ":")
            environment["GH_PROMPT_DISABLED"] = "1"
            environment["GIT_TERMINAL_PROMPT"] = "0"
            process.environment = environment
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [tool] + arguments
            process.currentDirectoryURL = directory
            process.standardOutput = outputFile
            process.standardError = errorFile
            let inputFile: FileHandle?
            if let input {
                try Data(input.utf8).write(to: stdin)
                inputFile = try FileHandle(forReadingFrom: stdin)
            } else {
                inputFile = nil
            }
            defer { try? inputFile?.close() }
            process.standardInput = inputFile ?? FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            let data = try Data(contentsOf: stdout)
            let result = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if process.terminationStatus != 0 || includeStandardError {
                let errorData = try Data(contentsOf: stderr)
                let details = String(decoding: errorData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if process.terminationStatus == 0 { return [result, details].joined(separator: "\n") }
                let summary = details.isEmpty ? result : details
                throw AppError(message: "\(tool) exited with status \(process.terminationStatus). \(summary.suffix(1800))")
            }
            return result
        }.value
    }

    static func isSignedInWithChatGPT(in directory: URL) async throws -> Bool {
        let status = try await run("codex", ["login", "status"], in: directory, includeStandardError: true)
        return status.localizedCaseInsensitiveContains("logged in using chatgpt")
    }

    static func decode<T: Decodable>(_ type: T.Type, from output: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(output.utf8))
    }
}

protocol CodexResponse: Decodable {
    static var schema: String { get }
}

struct AIQuestions: CodexResponse {
    var questions: [AIQuestion]

    static let schema = """
    {"type":"object","additionalProperties":false,"required":["questions"],"properties":{
      "questions":{"type":"array","items":{"type":"object","additionalProperties":false,
        "required":["title","reason","choices","required"],"properties":{
          "title":{"type":"string"},"reason":{"type":"string"},
          "choices":{"type":"array","items":{"type":"string"}},"required":{"type":"boolean"}
        }
      }}
    }}
    """
}

struct AIQuestion: Decodable {
    var title: String
    var reason: String
    var choices: [String]
    var required: Bool

    func question(parent: UUID? = nil, answer: String? = nil) -> Question {
        Question(title: title, reason: reason, choices: choices, required: required,
                 parent: parent, pathAnswer: answer)
    }
}

struct AIDraft: CodexResponse {
    static let schema = """
    {"type":"object","additionalProperties":false,"required":["purpose","requirements","checks","proposals"],"properties":{
      "purpose":{"type":"string"},
      "requirements":{"type":"array","items":{"type":"object","additionalProperties":false,
        "required":["text","questions"],"properties":{
          "text":{"type":"string"},"questions":{"type":"array","items":{"type":"string"}}
        }
      }},
      "checks":{"type":"array","items":{"type":"string"}},
      "proposals":{"type":"array","items":{"type":"object","additionalProperties":false,
        "required":["question","answer","important"],"properties":{
          "question":{"type":"string"},"answer":{"type":"string"},"important":{"type":"boolean"}
        }
      }}
    }}
    """

    struct Item: Decodable {
        var text: String
        var questions: [UUID]
    }

    struct Answer: Decodable {
        var question: UUID
        var answer: String
        var important: Bool
    }

    var purpose: String
    var requirements: [Item]
    var checks: [String]
    var proposals: [Answer]

    func specification(for questions: [Question]) throws -> Specification {
        let active = Set(questions.map(\.id))
        let unanswered = Set(questions.filter { $0.answer == nil }.map(\.id))
        let proposed = proposals.map(\.question)
        guard !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !requirements.isEmpty, !checks.isEmpty,
              requirements.allSatisfy({ Set($0.questions).isSubset(of: active) }),
              Set(proposed) == unanswered, proposed.count == unanswered.count,
              proposals.allSatisfy({ !$0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw AppError(message: "Codex returned an incomplete draft. Try again.")
        }
        return Specification(
            purpose: purpose,
            requirements: requirements.map { Requirement(text: $0.text, questions: $0.questions) },
            checks: checks,
            proposals: proposals.map { Proposal(question: $0.question, answer: $0.answer, important: $0.important) }
        )
    }
}

struct GitHubPullRequest: Decodable {
    struct Check: Decodable {
        var name: String?
        var context: String?
        var status: String?
        var conclusion: String?
        var state: String?

        var display: String {
            let result = conclusion.flatMap { $0.isEmpty ? nil : $0 } ?? state ?? status ?? "Pending"
            return "\(name ?? context ?? "Check"): \(result)"
        }
    }

    static let fields = "number,url,state,reviewDecision,statusCheckRollup"
    var number: Int
    var url: URL
    var state: String
    var reviewDecision: String?
    var statusCheckRollup: [Check]?
}
