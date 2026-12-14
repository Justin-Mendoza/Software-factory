import Foundation

public struct CodexSettings: Codable, Equatable {
    public enum Effort: String, CaseIterable, Codable {
        case codexDefault, minimal, low, medium, high, xhigh
    }

    public static let initial = CodexSettings(model: "gpt-6.2-sol", effort: .low)
    public static let cliDefaults = CodexSettings(model: nil, effort: .codexDefault)

    public let model: String?
    public let effort: Effort

    public init(model: String?, effort: Effort) {
        let model = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model?.isEmpty == false ? model : nil
        self.effort = effort
    }

    public var arguments: [String] {
        var arguments: [String] = []
        if let model {
            arguments += ["--model", model]
        }
        if effort != .codexDefault {
            arguments += ["-c", "model_reasoning_effort=\"\(effort.rawValue)\""]
        }
        return arguments
    }
}
