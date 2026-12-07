import FactoryCore
import SwiftUI

struct SpecPanel: View {
    let map: DecisionMap
    let snapshot: Specification?
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Specification").font(.headline)
                Spacer()
                Button { workspace.closeSpecification() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close specification")
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let draft = snapshot ?? map.draft {
                        specification(draft, outOfDate: snapshot == nil && map.isDraftOutOfDate)
                    } else if workspace.aiBusy {
                        Text("Generating the specification…")
                    } else {
                        Text(map.canDraft ? "Generate the specification from the active decisions." : "Answer the required questions to draft a specification.")
                            .foregroundStyle(FactoryColor.secondary)
                        if map.canDraft { Button("Draft spec") { workspace.updateDraft(for: map.id) } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            if snapshot == nil, let draft = map.draft {
                if map.isDraftOutOfDate {
                    Divider()
                    Button("Update draft") { workspace.updateDraft(for: map.id) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!map.canDraft || workspace.aiBusy)
                        .padding(16)
                } else if !draft.approved {
                    Divider()
                    Button("Approve specification") { workspace.approve(map.id) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!map.canApproveDraft || workspace.aiBusy)
                        .padding(16)
                }
            }
        }
        .background(FactoryColor.paper)
    }

    @ViewBuilder
    private func specification(_ draft: Specification, outOfDate: Bool) -> some View {
        Text(outOfDate ? "Out of date" : (draft.approved ? "Approved spec" : "Draft"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(FactoryColor.secondary)
        if outOfDate {
            Text(map.canDraft ? "Update the draft to use the current answers." : "Answer the required questions, then update the draft.")
                .font(.callout)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Purpose").font(.headline)
            Text(draft.purpose)
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Requirements").font(.headline)
            ForEach(Array(draft.requirements.enumerated()), id: \.offset) { _, requirement in
                Text(requirement.text)
                ForEach(requirement.questions, id: \.self) { question in questionLink(question) }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Acceptance checks").font(.headline)
            ForEach(Array(draft.checks.enumerated()), id: \.offset) { _, check in
                Label(check, systemImage: "circle").labelStyle(.titleAndIcon)
            }
        }
        if !draft.proposals.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Suggested answers").font(.headline)
                ForEach(draft.proposals, id: \.question) { proposal in
                    VStack(alignment: .leading, spacing: 5) {
                        questionLink(proposal.question)
                        Text(proposal.answer)
                        Text("Suggested by AI").font(.caption).foregroundStyle(FactoryColor.secondary)
                        if proposal.important && !outOfDate {
                            if proposal.confirmed {
                                Label("Confirmed", systemImage: "checkmark").font(.caption)
                            } else {
                                Button("Confirm answer") { workspace.confirm(proposal.question, in: map.id) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func questionLink(_ id: UUID) -> some View {
        Button {
            workspace.reveal(id, in: map)
        } label: {
            Label(map.questions.first { $0.id == id }?.title ?? "Show question",
                  systemImage: "arrow.turn.down.right")
                .font(.callout)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.link)
    }
}
