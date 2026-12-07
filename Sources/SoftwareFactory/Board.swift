import AppKit
import FactoryCore
import SwiftUI

struct Board: View {
    let start: (UUID) -> Void
    @EnvironmentObject private var workspace: Workspace
    @State private var completeExpanded = false
    @State private var progressTargeted = false
    @State private var completeTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.split.3x1")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FactoryColor.accentDeep)
                    .frame(width: 31, height: 31)
                    .background(FactoryColor.lavender.opacity(0.64), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text("Build board")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("Created specs", icon: "doc.text", color: FactoryColor.lavender) {
                        ForEach(workspace.data.maps.filter(isCreated)) { map in
                            createdCard(map)
                        }
                    }
                    section("In progress", icon: "arrow.clockwise", color: FactoryColor.peach) {
                        ForEach(workspace.data.builds.filter(isInProgress)) { build in
                            buildCard(build)
                        }
                    }
                    .background(progressTargeted ? FactoryColor.lavender.opacity(0.55) : .clear,
                                in: RoundedRectangle(cornerRadius: 8))
                    .dropDestination(for: String.self) { items, _ in
                        guard let id = items.first.flatMap(UUID.init(uuidString:)),
                              let map = workspace.data.maps.first(where: { $0.id == id }),
                              isCreated(map), !workspace.aiBusy, map.approvedSpecification != nil else { return false }
                        start(id)
                        return true
                    } isTargeted: { progressTargeted = $0 }

                    section("Testing", icon: "checkmark.shield", color: FactoryColor.sage) {
                        ForEach(workspace.data.builds.filter { $0.step == .testing }) { build in
                            buildCard(build).draggable(build.id.uuidString)
                        }
                    }
                    DisclosureGroup("Complete", isExpanded: $completeExpanded) {
                        ForEach(workspace.data.builds.filter { $0.step == .complete }) { build in
                            buildCard(build)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(7)
                    .frame(minHeight: 44)
                    .background(completeTargeted ? FactoryColor.sage : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .dropDestination(for: String.self) { items, _ in
                        guard let id = items.first.flatMap(UUID.init(uuidString:)),
                              workspace.data.builds.contains(where: { $0.id == id && $0.step == .testing }) else { return false }
                        workspace.refresh(id, complete: true)
                        return true
                    } isTargeted: { completeTargeted = $0 }
                }
                .padding(12)
            }
        }
        .task {
            while !Task.isCancelled {
                for build in workspace.data.builds where build.step == .testing { workspace.refresh(build.id) }
                try? await Task.sleep(for: .seconds(45))
            }
        }
        .background {
            LinearGradient(colors: [FactoryColor.paper, FactoryColor.canvas],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func isCreated(_ map: DecisionMap) -> Bool {
        guard let spec = map.draft else { return false }
        return map.isDraftOutOfDate || !workspace.data.builds.contains { $0.specification.id == spec.id }
    }

    private func isInProgress(_ build: Build) -> Bool {
        build.step != .testing && build.step != .complete
    }

    private func section<Content: View>(_ title: String, icon: String, color: Color,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(FactoryColor.ink)
                    .frame(width: 23, height: 23)
                    .background(color, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold))
            }
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
        .padding(7)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func createdCard(_ map: DecisionMap) -> some View {
        if !workspace.aiBusy && map.approvedSpecification != nil {
            mapCard(map).draggable(map.id.uuidString)
                .contextMenu { Button("Start build") { start(map.id) } }
        } else {
            mapCard(map)
        }
    }

    private func mapCard(_ map: DecisionMap) -> some View {
        card {
            Button(map.idea) { workspace.open(map.id, specification: true) }.buttonStyle(.plain)
                .font(.callout.weight(.semibold))
            Text(map.isDraftOutOfDate ? "Out of date" : (map.approvedSpecification != nil ? "Approved spec" : "Draft"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(FactoryColor.ink)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(map.approvedSpecification != nil ? FactoryColor.sage : FactoryColor.lavender.opacity(0.65),
                            in: Capsule())
        }
    }

    private func buildCard(_ build: Build) -> some View {
        card {
            Button(build.idea) {
                workspace.openBuild(build)
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            if !isInProgress(build) {
                if let url = build.url {
                    Link("Pull request #\(build.number ?? 0)", destination: url).font(.callout)
                }
                Text(build.review).font(.caption)
                if build.step == .testing {
                    if build.checks.isEmpty { Text("No GitHub checks reported").font(.caption) }
                    ForEach(Array(build.checks.enumerated()), id: \.offset) { _, check in
                        Text(check).font(.caption)
                    }
                }
            } else {
                Text(stepName(build)).font(.caption)
                if workspace.running.contains(build.id) {
                    ProgressView().controlSize(.small)
                    Button("Cancel build") { workspace.cancelBuild(build.id) }
                } else {
                    Button(build.failure == nil ? "Resume" : "Retry step") { workspace.run(build.id) }
                    if workspace.canRetryWithCurrentSettings(build) {
                        Button("Retry with current settings") { workspace.retryWithCurrentSettings(build.id) }
                    }
                }
            }
            if let failure = build.failure {
                Text(failure).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .contextMenu {
            if build.step == .testing {
                Button("Refresh GitHub status") { workspace.refresh(build.id) }
                Button("Move to Complete") { workspace.refresh(build.id, complete: true) }
            }
        }
    }

    private func stepName(_ build: Build) -> String {
        let step: String
        switch build.step {
        case .prepare: step = "Prepare working directory"
        case .implement: step = "Run Codex"
        case .commit: step = "Commit changes"
        case .push: step = "Push branch"
        case .pullRequest: step = "Open pull request"
        case .testing: step = "Review in GitHub"
        case .complete: step = "Complete"
        }
        return build.failure == nil ? step : "Failed: \(step)"
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(FactoryColor.paper, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(FactoryColor.line.opacity(0.85)) }
            .shadow(color: FactoryColor.ink.opacity(0.065), radius: 5, x: 0, y: 2)
    }
}

struct ProjectSetup: View {
    let project: Project?
    let onConfirm: (Project) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var candidate: Project?
    @State private var branch = ""
    @State private var failure: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("GitHub project").font(.title2.bold())
            Button("Select local Git directory…", action: chooseDirectory).disabled(working)
            if let candidate {
                Text(candidate.directory).textSelection(.enabled)
                LabeledContent("Repository", value: candidate.repository)
                TextField("Target branch", text: $branch)
            }
            if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Confirm project", action: confirm).keyboardShortcut(.defaultAction)
                    .disabled(candidate == nil || branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            candidate = project
            branch = project?.base ?? ""
        }
    }

    private func chooseDirectory() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        working = true
        candidate = nil
        failure = nil
        Task {
            defer { working = false }
            do {
                let project = try await BuildRunner.inspect(url)
                candidate = project
                branch = project.base
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func confirm() {
        guard var project = candidate else { return }
        project.base = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                try await BuildRunner.verify(project)
                onConfirm(project)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
