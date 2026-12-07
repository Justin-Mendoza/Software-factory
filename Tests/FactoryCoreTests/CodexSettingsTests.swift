import FactoryCore
import XCTest

final class CodexSettingsTests: XCTestCase {
    func testInitialSettingsOverrideTheLocalCLI() {
        XCTAssertEqual(CodexSettings.initial.arguments, [
            "--model", "gpt-6.2-sol", "-c", "model_reasoning_effort=\"low\""
        ])
        XCTAssertTrue(CodexSettings.cliDefaults.arguments.isEmpty)
        XCTAssertEqual(CodexSettings(model: " \n ", effort: .high).arguments, [
            "-c", "model_reasoning_effort=\"high\""
        ])
    }

    func testBuildKeepsItsSettingsWhenItIsReloaded() throws {
        let model = CodexSettings(model: " chosen-model ", effort: .medium)
        let project = Project(directory: "/tmp/project", repository: "owner/project", base: "main")
        let spec = Specification(purpose: "Test", requirements: [], checks: [], proposals: [])
        var build = Build(map: UUID(), idea: "Test", specification: spec, project: project, codexSettings: model)
        let snapshot = try JSONEncoder().encode(build)
        build.codexSettings = .initial
        let restored = try JSONDecoder().decode(Build.self, from: snapshot)
        XCTAssertEqual(restored.codexSettings?.model, "chosen-model")
        XCTAssertEqual(restored.codexSettings?.effort, .medium)
        XCTAssertNotEqual(restored.codexSettings, build.codexSettings)

        build.codexSettings = nil
        let legacy = try JSONDecoder().decode(Build.self, from: JSONEncoder().encode(build))
        XCTAssertEqual(legacy.codexSettings ?? .cliDefaults, .cliDefaults)
    }
}
