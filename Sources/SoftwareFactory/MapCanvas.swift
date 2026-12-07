import FactoryCore
import SwiftUI

private struct MapNode: Identifiable {
    let question: Question
    let parent: UUID?
    let position: CGPoint
    let width: CGFloat
    let height: CGFloat
    let palette: Int
    var id: UUID { question.id }
}

private struct MapLayout {
    var nodes: [MapNode] = []
    private var lane: CGFloat = 0

    init(map: DecisionMap, expanded: UUID?) {
        let questions = map.visibleQuestions
        let root = CGPoint(x: map.rootX, y: map.rootY)
        if let branch = questions.first(where: { $0.id == map.rootQuestion }) {
            let height: CGFloat = expanded == branch.id ? 315 : 78
            lane = root.y
            let y = place(branch, parent: nil, x: root.x, color: 0, questions: questions, expanded: expanded)
            nodes = nodes.map {
                MapNode(question: $0.question, parent: $0.parent,
                        position: CGPoint(x: $0.position.x, y: $0.position.y - y + root.y),
                        width: $0.width, height: $0.id == branch.id ? height : $0.height, palette: $0.palette)
            }
        } else {
            let first = questions.filter { $0.parent == nil }
            for (index, question) in first.enumerated() {
                _ = place(question, parent: nil, x: root.x + 295, color: index % 3,
                          questions: questions, expanded: expanded)
            }
            if let top = nodes.map(\.position.y).min(), let bottom = nodes.map(\.position.y).max() {
                let shift = root.y - (top + bottom) / 2
                nodes = nodes.map {
                    MapNode(question: $0.question, parent: $0.parent,
                            position: CGPoint(x: $0.position.x, y: $0.position.y + shift),
                            width: $0.width, height: $0.height, palette: $0.palette)
                }
            }
        }
    }

    private mutating func place(_ question: Question, parent: UUID?, x: CGFloat, color: Int,
                                questions: [Question], expanded: UUID?) -> CGFloat {
        let isOpen = question.id == expanded
        let width: CGFloat = isOpen ? 290 : 218
        let height: CGFloat = isOpen ? 315 : 78
        let children = questions.filter { $0.parent == question.id }
        let y: CGFloat
        if children.isEmpty {
            y = lane + height / 2
            lane += height + 28
        } else {
            let start = lane
            var positions: [CGFloat] = []
            for child in children {
                positions.append(place(
                    child, parent: question.id, x: x + (isOpen ? 350 : 295), color: color,
                    questions: questions, expanded: expanded
                ))
            }
            y = ((positions.first ?? start) + (positions.last ?? start)) / 2
            lane = max(lane, start + height + 28, y + height / 2 + 28)
        }
        nodes.append(MapNode(question: question, parent: parent, position: CGPoint(x: x, y: y),
                             width: width, height: height, palette: color))
        return y
    }
}

private struct Blob: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(28, min(w, h) * 0.35)
        var path = Path()
        path.move(to: CGPoint(x: r, y: 4))
        path.addQuadCurve(to: CGPoint(x: w - r, y: 2), control: CGPoint(x: w * 0.53, y: -3))
        path.addQuadCurve(to: CGPoint(x: w - 1, y: r + 4), control: CGPoint(x: w - 1, y: 1))
        path.addQuadCurve(to: CGPoint(x: w - 5, y: h - r), control: CGPoint(x: w + 3, y: h * 0.55))
        path.addQuadCurve(to: CGPoint(x: w - r, y: h - 4), control: CGPoint(x: w - 6, y: h - 5))
        path.addQuadCurve(to: CGPoint(x: r + 4, y: h - 2), control: CGPoint(x: w * 0.51, y: h + 2))
        path.addQuadCurve(to: CGPoint(x: 2, y: h - r), control: CGPoint(x: 3, y: h - 1))
        path.addQuadCurve(to: CGPoint(x: 1, y: r), control: CGPoint(x: -2, y: h * 0.44))
        path.addQuadCurve(to: CGPoint(x: r, y: 4), control: CGPoint(x: 2, y: 5))
        path.closeSubpath()
        return path
    }
}

struct MapCanvas: View {
    let map: DecisionMap
    @EnvironmentObject private var workspace: Workspace
    @State private var pan = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var zoom: CGFloat = 1
    @GestureState private var magnify: CGFloat = 1
    @State private var idea = ""
    @State private var enteringIdea = false
    @FocusState private var ideaFocus: Bool

    private var scale: CGFloat { min(2, max(0.35, zoom * magnify)) }

    var body: some View {
        GeometryReader { area in
            let layout = MapLayout(map: map, expanded: workspace.openedQuestion)
            ZStack(alignment: .topLeading) {
                FactoryColor.canvas
                    .contentShape(Rectangle())
                    .gesture(DragGesture().updating($drag) { value, state, _ in
                        state = value.translation
                    }.onEnded { value in
                        pan.width += value.translation.width
                        pan.height += value.translation.height
                    })
                    .gesture(SpatialTapGesture(count: 2).onEnded { tap in
                        guard map.idea.isEmpty else { return }
                        workspace.placeRoot(on: map.id, x: (tap.location.x - pan.width) / scale,
                                            y: (tap.location.y - pan.height) / scale)
                        enteringIdea = true
                        ideaFocus = true
                    })
                if map.idea.isEmpty && !enteringIdea {
                    Text("Double-click to add your idea")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(FactoryColor.secondary)
                        .position(x: area.size.width / 2, y: area.size.height / 2)
                        .allowsHitTesting(false)
                }
                connectors(layout.nodes)
                if map.rootQuestion == nil && (!map.idea.isEmpty || enteringIdea) { root }
                ForEach(layout.nodes) { node in
                    let parent = layout.nodes.first { $0.id == node.parent }
                    let offset = CGSize(width: ((parent?.position.x ?? map.rootX) - node.position.x) * scale,
                                        height: ((parent?.position.y ?? map.rootY) - node.position.y) * scale)
                    QuestionBlob(
                        question: node.question, map: map,
                        expanded: workspace.openedQuestion == node.id,
                        fill: FactoryColor.branchFills[node.palette], line: FactoryColor.branchLines[node.palette]
                    )
                    .frame(width: node.width, height: node.height)
                    .scaleEffect(scale)
                    .position(project(node.position))
                    .transition(.offset(offset).combined(with: .opacity))
                    .zIndex(workspace.openedQuestion == node.id ? 1 : 0)
                }
            }
            .contentShape(Rectangle())
            .gesture(MagnifyGesture().updating($magnify) { value, state, _ in
                state = value.magnification
            }.onEnded { value in
                zoom = min(2, max(0.35, zoom * value.magnification))
            })
            .clipped()
            .overlay(alignment: .topLeading) {
                if let branch = map.rootQuestion {
                    Button { workspace.returnToParent(of: branch) } label: {
                        Label("Back to parent map", systemImage: "arrow.left")
                    }
                    .padding(14)
                }
            }
            .overlay(alignment: .bottomLeading) {
                controls
            }
            .onAppear {
                if map.rootQuestion != nil {
                    pan = CGSize(width: 150 - map.rootX, height: area.size.height / 2 - map.rootY)
                }
            }
            .onChange(of: workspace.openedQuestion) { _, question in
                guard let question,
                      let item = MapLayout(map: map, expanded: question).nodes.first(where: { $0.id == question }) else { return }
                let point = project(item.position)
                if point.x < 150 || point.x > area.size.width - 150 ||
                    point.y < 160 || point.y > area.size.height - 160 {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        pan = CGSize(width: area.size.width / 2 - item.position.x * scale,
                                     height: area.size.height / 2 - item.position.y * scale)
                    }
                }
            }
        }
    }

    private func project(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * scale + pan.width + drag.width,
                y: point.y * scale + pan.height + drag.height)
    }

    private func connectors(_ nodes: [MapNode]) -> some View {
        Canvas { context, _ in
            for node in nodes where node.id != map.rootQuestion {
                let parent = nodes.first { $0.id == node.parent }
                let start = parent.map { CGPoint(x: $0.position.x + $0.width / 2 - 5, y: $0.position.y) }
                    ?? CGPoint(x: map.rootX + 94, y: map.rootY)
                let end = CGPoint(x: node.position.x - node.width / 2 + 4, y: node.position.y)
                let a = project(start)
                let b = project(end)
                let mid = (a.x + b.x) / 2
                var path = Path()
                path.move(to: a)
                path.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
                context.stroke(path, with: .color(FactoryColor.branchLines[node.palette]), lineWidth: 2 * scale)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var root: some View {
        Group {
            if enteringIdea {
                TextField("Enter your idea", text: $idea)
                    .textFieldStyle(.roundedBorder)
                    .focused($ideaFocus)
                    .task { ideaFocus = true }
                    .onSubmit {
                        guard !idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        workspace.changeIdea(on: map.id, to: idea)
                        enteringIdea = false
                    }
            } else {
                Text(map.idea)
                    .font(.headline)
                    .lineLimit(4)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(14)
        .frame(width: 194, height: 86)
        .background(FactoryColor.paper, in: Blob())
        .overlay { Blob().strokeBorderFallback(FactoryColor.line) }
        .scaleEffect(scale)
        .position(project(CGPoint(x: map.rootX, y: map.rootY)))
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { zoom = max(0.35, zoom / 1.2) } label: { Image(systemName: "minus") }
                .accessibilityLabel("Zoom out")
            Text("\(Int(scale * 100))%").monospacedDigit()
            Button { zoom = min(2, zoom * 1.2) } label: { Image(systemName: "plus") }
                .accessibilityLabel("Zoom in")
            if !map.idea.isEmpty {
                Divider().frame(height: 16)
                let total = map.activeQuestions.filter(\.required).count
                if !map.activeQuestions.isEmpty {
                    Text("\(total - map.unansweredRequired) of \(total) required")
                        .foregroundStyle(FactoryColor.secondary)
                    Button(map.draft == nil ? "Draft spec" : "Open spec") { workspace.draft(for: map.id) }
                        .disabled(!map.canDraft || workspace.aiBusy)
                } else if map.rootQuestion == nil {
                    Button("Generate questions") { workspace.mainQuestions(for: map.id) }
                        .disabled(workspace.aiBusy)
                }
            }
        }
        .font(.callout)
        .padding(8)
        .background(FactoryColor.paper, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(FactoryColor.line) }
        .padding(14)
    }
}

private struct QuestionBlob: View {
    let question: Question
    let map: DecisionMap
    let expanded: Bool
    let fill: Color
    let line: Color
    @State private var answer = ""
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        Group {
            if map.detached.contains(question.id) {
                Button { workspace.followLink(question.id) } label: {
                    Label(question.title, systemImage: "arrow.up.right.square")
                        .font(.headline).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens branch map")
            } else if expanded {
                content
            } else {
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                        workspace.openedQuestion = question.id
                    }
                } label: {
                    Text(question.title).font(.headline).multilineTextAlignment(.center).lineLimit(3)
                        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityHint(question.required ? "Required question. \(question.reason)" : "Open question")
            }
        }
        .background(fill, in: Blob())
        .overlay { Blob().strokeBorderFallback(line.opacity(0.55)) }
        .contentShape(Blob())
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(question.title).font(.headline).lineLimit(3)
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                        workspace.openedQuestion = nil
                    }
                } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Close question")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text((question.required ? "Required. " : "") + question.reason)
                        .font(.callout).foregroundStyle(FactoryColor.secondary)
                    if let saved = question.answer {
                        Text("Answer: \(saved)").font(.callout.weight(.medium))
                    } else if let proposal = map.draft?.proposals.first(where: { $0.question == question.id }) {
                        Text("\(proposal.answer) · Suggested by AI").font(.callout)
                    }
                    ForEach(Array(Set(question.choices + question.exploredAnswers)).sorted(), id: \.self) { choice in
                        Button {
                            workspace.answer(question, with: choice, in: map.id)
                        } label: {
                            HStack {
                                Image(systemName: question.answer == choice ? "checkmark.circle.fill" : "circle")
                                Text(choice).multilineTextAlignment(.leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(workspace.aiBusy)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                TextField("Custom answer", text: $answer)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveAnswer)
                Button("Save", action: saveAnswer)
                    .disabled(workspace.aiBusy || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if question.parent != nil, question.id != map.rootQuestion {
                Button("Move branch to new map") { workspace.detach(question, from: map.id) }
                    .buttonStyle(.link)
                    .disabled(workspace.aiBusy)
            }
        }
        .padding(18)
        .onAppear { answer = question.answer ?? "" }
    }

    private func saveAnswer() {
        workspace.answer(question, with: answer, in: map.id)
    }
}

private extension Blob {
    func strokeBorderFallback(_ color: Color) -> some View {
        stroke(color, lineWidth: 1).allowsHitTesting(false)
    }
}
