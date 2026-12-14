import AppKit
import FactoryCore
import SwiftUI

private let startingNodeSize = CGSize(width: 194, height: 86)

private extension StartingIdea {
    var position: CGPoint { CGPoint(x: x, y: y) }
}

private struct MapNode: Identifiable {
    let question: Question
    let parent: UUID?
    let startingIdea: UUID?
    var position: CGPoint
    var width: CGFloat = 218
    var height: CGFloat = 78
    let palette: Int
    var id: UUID { question.id }
}

private struct MapLayout {
    let ideas: [StartingIdea]
    private(set) var nodes: [MapNode] = []
    private var lane: CGFloat = 0

    init(map: DecisionMap, expanded: UUID?) {
        ideas = map.startingIdeas
        let questions = map.visibleQuestions
        let children = Dictionary(grouping: questions, by: \.parent)
        var occupied = ideas.map { idea in
            CGRect(x: idea.position.x - startingNodeSize.width / 2, y: idea.position.y - startingNodeSize.height / 2,
                   width: startingNodeSize.width, height: startingNodeSize.height)
        }
        if let branch = questions.first(where: { $0.id == map.rootQuestion }) {
            let root = CGPoint(x: map.rootX, y: map.rootY)
            let y = place(branch, parent: nil, startingIdea: nil, x: root.x, color: 0, children: children)
            shift(0..<nodes.count, by: root.y - y)
            occupied.append(bounds(for: 0..<nodes.count))
        }
        let mainQuestions = Dictionary(grouping: children[nil] ?? []) { $0.startingIdea ?? map.id }
        for idea in ideas {
            let start = nodes.count
            lane = 0
            for (index, question) in (mainQuestions[idea.id] ?? []).enumerated() {
                _ = place(question, parent: nil, startingIdea: idea.id, x: idea.position.x + 295,
                          color: index % 3, children: children)
            }
            let newNodes = start..<nodes.count
            guard !newNodes.isEmpty else { continue }
            let range = bounds(for: newNodes)
            shift(newNodes, by: idea.position.y - range.midY)
            var group = bounds(for: newNodes)
            while let obstacle = occupied.first(where: { group.insetBy(dx: -16, dy: -18).intersects($0) }) {
                let offset = obstacle.maxY + 20 - group.minY
                shift(newNodes, by: offset)
                group = group.offsetBy(dx: 0, dy: offset)
            }
            occupied.append(group)
        }
        if let index = nodes.firstIndex(where: { $0.id == expanded }) {
            expand(index)
        }
    }

    private mutating func place(_ question: Question, parent: UUID?, startingIdea: UUID?, x: CGFloat, color: Int,
                                children: [UUID?: [Question]]) -> CGFloat {
        let descendants = children[question.id] ?? []
        let y: CGFloat
        if descendants.isEmpty {
            y = lane
            lane += 106
        } else {
            var positions: [CGFloat] = []
            for child in descendants {
                positions.append(place(child, parent: question.id, startingIdea: startingIdea,
                                       x: x + 295, color: color, children: children))
            }
            y = ((positions.first ?? lane) + (positions.last ?? lane)) / 2
        }
        nodes.append(MapNode(question: question, parent: parent, startingIdea: startingIdea,
                             position: CGPoint(x: x, y: y), palette: color))
        return y
    }

    private func bounds(for indices: Range<Int>) -> CGRect {
        indices.reduce(CGRect.null) { bounds, index in
            let node = nodes[index]
            return bounds.union(CGRect(x: node.position.x - node.width / 2, y: node.position.y - node.height / 2,
                                       width: node.width, height: node.height))
        }
    }

    private mutating func shift(_ indices: Range<Int>, by offset: CGFloat) {
        for index in indices { nodes[index].position.y += offset }
    }

    private mutating func expand(_ selected: Int) {
        nodes[selected].width = 290
        nodes[selected].height = 315
        let column = nodes.indices.filter {
            abs(nodes[$0].position.x - nodes[selected].position.x) < (nodes[$0].width + nodes[selected].width) / 2 + 12
        }
            .sorted { nodes[$0].position.y < nodes[$1].position.y }
        guard let pivot = column.firstIndex(of: selected) else { return }
        var edge = nodes[selected].position.y - nodes[selected].height / 2
        for index in column[..<pivot].reversed() {
            let center = min(nodes[index].position.y, edge - 28 - nodes[index].height / 2)
            nodes[index].position.y = center
            edge = center - nodes[index].height / 2
        }
        edge = nodes[selected].position.y + nodes[selected].height / 2
        for index in column.dropFirst(pivot + 1) {
            let center = max(nodes[index].position.y, edge + 28 + nodes[index].height / 2)
            nodes[index].position.y = center
            edge = center + nodes[index].height / 2
        }
    }
}

private struct BranchBirth: AnimatableModifier {
    var progress: CGFloat
    let offset: CGSize
    let fill: Color

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let distance = hypot(offset.width, offset.height)
        let remaining = max(0, min(1, 1 - progress))
        let traveled = 1 - remaining
        let thickness = min(24, distance * traveled * 0.14) * remaining
        return content
            .background {
                if distance > 0 && thickness > 0 {
                    GeometryReader { shape in
                        let end = CGPoint(x: shape.size.width / 2, y: shape.size.height / 2)
                        let start = CGPoint(x: end.x + offset.width * traveled, y: end.y + offset.height * traveled)
                        Path { path in
                            let normal = CGVector(dx: -offset.height / distance, dy: offset.width / distance)
                            path.move(to: CGPoint(x: start.x + normal.dx * thickness, y: start.y + normal.dy * thickness))
                            path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2, y: start.y))
                            path.addQuadCurve(
                                to: CGPoint(x: start.x - normal.dx * thickness, y: start.y - normal.dy * thickness),
                                control: CGPoint(x: (start.x + end.x) / 2, y: end.y)
                            )
                            path.closeSubpath()
                        }
                        .fill(fill)
                    }
                    .allowsHitTesting(false)
                }
            }
            .offset(x: offset.width * remaining, y: offset.height * remaining)
    }
}

struct MapCanvas: View {
    let map: DecisionMap
    @EnvironmentObject private var workspace: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var drift = MapDrift()
    @State private var hoveredNode: UUID?
    @State private var pan = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var zoom: CGFloat = 1
    @GestureState private var magnify: CGFloat = 1
    @State private var idea = ""
    @State private var ideaPosition: CGPoint?
    @FocusState private var ideaFocus: Bool

    private var scale: CGFloat { min(2, max(0.35, zoom * magnify)) }

    var body: some View {
        GeometryReader { area in
            canvas(size: area.size)
                .overlay(alignment: .topLeading) { backButton }
                .overlay(alignment: .bottomLeading) { controls }
                .onAppear {
                    if map.rootQuestion != nil {
                        pan = CGSize(width: 150 - CGFloat(map.rootX), height: area.size.height / 2 - CGFloat(map.rootY))
                    }
                    syncDrift()
                    centerQuestion(workspace.openedQuestion, in: area.size)
                }
                .onChange(of: workspace.openedQuestion) { _, question in
                    syncDrift()
                    centerQuestion(question, in: area.size)
                }
                .onChange(of: map.visibleQuestions.map(\.id)) { _, visible in
                    if let hoveredNode, hoveredNode != map.id, !visible.contains(hoveredNode) {
                        hover(hoveredNode, isInside: false)
                    }
                }
                .transaction {
                    if reduceMotion {
                        $0.animation = nil
                        $0.disablesAnimations = true
                    }
                }
        }
    }

    private func canvas(size: CGSize) -> some View {
        let layout = MapLayout(map: map, expanded: workspace.openedQuestion)
        let paused = reduceMotion || scenePhase != .active || map.idea.isEmpty
        return ZStack(alignment: .topLeading) {
            canvasBackground
            if map.idea.isEmpty && ideaPosition == nil {
                MapEmptyPrompt()
                    .position(x: size.width / 2, y: size.height / 2)
                    .allowsHitTesting(false)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { context in
                mapContents(layout, at: context.date)
            }
        }
        .overlayPreferenceValue(ChoiceScrollBounds.self) { bounds in
            GeometryReader { geometry in
                CanvasScrollRegion(excluded: bounds.map { geometry[$0] }) { delta in
                    pan.width += delta.width
                    pan.height += delta.height
                }
            }
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(zoomGesture)
        .clipped()
    }

    private func mapContents(_ layout: MapLayout, at date: Date) -> some View {
        let offsets = Dictionary(uniqueKeysWithValues: layout.nodes.map { ($0.id, nodeDrift($0.id, at: date)) })
        let roots = Dictionary(uniqueKeysWithValues: layout.ideas.map { ($0.id, $0.position) })
        let rootOffsets = Dictionary(uniqueKeysWithValues: layout.ideas.map { ($0.id, nodeDrift($0.id, at: date)) })
        let nodes = Dictionary(uniqueKeysWithValues: layout.nodes.map { ($0.id, $0) })
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            connectors(layout.nodes, nodesByID: nodes, offsets: offsets, roots: roots, rootOffsets: rootOffsets)
            ForEach(layout.ideas) { root in
                rootNode(root, contour: nodeContour(root.id, at: date))
                    .offset(rootOffsets[root.id] ?? .zero)
                    .onHover { hover(root.id, isInside: $0) }
            }
            ForEach(layout.nodes) { node in
                let parent = node.parent.flatMap { nodes[$0]?.position }
                    ?? node.startingIdea.flatMap { roots[$0] }
                questionNode(node, origin: parent, drift: offsets[node.id] ?? .zero,
                             contour: nodeContour(node.id, at: date))
            }
            if let ideaPosition { ideaEditor(at: ideaPosition).zIndex(2) }
        }
    }

    private func nodeDrift(_ id: UUID, at date: Date) -> CGSize {
        guard !reduceMotion else { return .zero }
        let offset = drift.offset(for: id, at: date)
        return CGSize(width: offset.width * scale, height: offset.height * scale)
    }

    private func nodeContour(_ id: UUID, at date: Date) -> CGSize {
        reduceMotion ? .zero : drift.contour(for: id, at: date)
    }

    private func displaced(_ point: CGPoint, by offset: CGSize) -> CGPoint {
        CGPoint(x: point.x + offset.width, y: point.y + offset.height)
    }

    private func hover(_ id: UUID, isInside: Bool) {
        if isInside {
            hoveredNode = id
        } else if hoveredNode == id {
            hoveredNode = nil
        }
        syncDrift()
    }

    private func syncDrift() {
        drift.setPaused(Set([hoveredNode, workspace.openedQuestion].compactMap { $0 }), at: .now)
    }

    private var canvasBackground: some View {
        MapBackdrop()
            .contentShape(Rectangle())
            .simultaneousGesture(panGesture)
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                guard ideaPosition == nil else { return }
                idea = ""
                ideaPosition = CGPoint(x: (tap.location.x - pan.width) / scale,
                                       y: (tap.location.y - pan.height) / scale)
                ideaFocus = true
            })
    }

    private var panGesture: some Gesture {
        DragGesture().updating($drag) { value, state, _ in
            state = value.translation
        }.onEnded { value in
            pan.width += value.translation.width
            pan.height += value.translation.height
        }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture().updating($magnify) { value, state, _ in
            state = value.magnification
        }.onEnded { value in
            zoom = min(2, max(0.35, zoom * value.magnification))
        }
    }

    @ViewBuilder
    private var backButton: some View {
        if let branch = map.rootQuestion {
            Button { workspace.returnToParent(of: branch) } label: {
                Label("Back to parent map", systemImage: "arrow.left")
            }
            .padding(14)
        }
    }

    private func questionNode(_ node: MapNode, origin: CGPoint?, drift: CGSize, contour: CGSize) -> some View {
        let x = origin?.x ?? node.position.x
        let y = origin?.y ?? node.position.y
        let offset = CGSize(width: (x - node.position.x) * scale, height: (y - node.position.y) * scale)
        let expanded = workspace.openedQuestion == node.id
        let fill = FactoryColor.branchFills[node.palette]
        let transition = AnyTransition.modifier(
            active: BranchBirth(progress: 0, offset: offset, fill: fill),
            identity: BranchBirth(progress: 1, offset: offset, fill: fill)
        )
        return QuestionBlob(question: node.question, map: map, expanded: expanded, hovered: hoveredNode == node.id,
                            fill: fill, line: FactoryColor.branchLines[node.palette], shape: Blob(contour: contour))
            .onHover { hover(node.id, isInside: $0) }
            .frame(width: node.width, height: node.height)
            .scaleEffect(scale)
            .position(project(node.position))
            .offset(drift)
            .transition(reduceMotion ? .identity : transition)
            .zIndex(expanded ? 1 : 0)
    }

    private func centerQuestion(_ question: UUID?, in size: CGSize) {
        guard let question,
              let item = MapLayout(map: map, expanded: question).nodes.first(where: { $0.id == question }) else { return }
        let offset = nodeDrift(question, at: .now)
        let point = displaced(project(item.position), by: offset)
        if point.x < 150 || point.x > size.width - 150 || point.y < 160 || point.y > size.height - 160 {
            withAnimation(.easeInOut(duration: 0.28)) {
                pan = CGSize(width: size.width / 2 - item.position.x * scale - offset.width,
                             height: size.height / 2 - item.position.y * scale - offset.height)
            }
        }
    }

    private func project(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * scale + pan.width + drag.width,
                y: point.y * scale + pan.height + drag.height)
    }

    private func connectors(_ nodes: [MapNode], nodesByID: [UUID: MapNode],
                            offsets: [UUID: CGSize], roots: [UUID: CGPoint],
                            rootOffsets: [UUID: CGSize]) -> some View {
        ForEach(nodes) { node in
            let parent = node.parent.flatMap { nodesByID[$0] }
            let root = node.startingIdea.flatMap { roots[$0] }
            let rootEdge = root.map { CGPoint(x: $0.x + startingNodeSize.width / 2 - 3, y: $0.y) }
            if let start = parent.map({ CGPoint(x: $0.position.x + $0.width / 2 - 5, y: $0.position.y) }) ?? rootEdge {
                let end = CGPoint(x: node.position.x - node.width / 2 + 4, y: node.position.y)
                let startOffset = node.parent.flatMap { offsets[$0] }
                    ?? node.startingIdea.flatMap { rootOffsets[$0] } ?? .zero
                let endOffset = offsets[node.id] ?? .zero
                let color = FactoryColor.branchLines[node.palette]
                BranchCurve(start: project(start), end: project(end),
                            startOffset: startOffset, endOffset: endOffset)
                    .stroke(
                        LinearGradient(colors: [color.opacity(0.94), color.opacity(0.56)],
                                       startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 2.8 * scale, lineCap: .round)
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func rootNode(_ root: StartingIdea, contour: CGSize) -> some View {
        let generated = map.hasMainQuestions(for: root.id)
        let pending = workspace.mainQuestionsPending(for: map.id, startingIdea: root.id)
        return startingBlob(at: root.position, contour: contour) {
            VStack(spacing: 5) {
                Text(root.title)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(generated ? 4 : 2)
                    .multilineTextAlignment(.center)
                if !generated {
                    if pending {
                        ProgressView().controlSize(.small).tint(.white)
                            .accessibilityLabel("Generating questions")
                    } else {
                        Button("Generate questions") {
                            workspace.mainQuestions(for: map.id, startingIdea: root.id)
                        }
                        .buttonStyle(.link)
                        .tint(.white)
                        .font(.caption)
                    }
                }
            }
        }
    }

    private func ideaEditor(at position: CGPoint) -> some View {
        startingBlob(at: position, contour: .zero) {
            TextField("Enter your idea", text: $idea)
                .textFieldStyle(.roundedBorder)
                .focused($ideaFocus)
                .task { ideaFocus = true }
                .onSubmit {
                    guard !idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    workspace.addStartingIdea(idea, to: map.id, x: position.x, y: position.y)
                    ideaPosition = nil
                }
                .onExitCommand { ideaPosition = nil }
        }
    }

    private func startingBlob<Content: View>(at position: CGPoint, contour: CGSize,
                                             @ViewBuilder content: () -> Content) -> some View {
        let shape = Blob(contour: contour)
        return content()
            .padding(14)
            .frame(width: startingNodeSize.width, height: startingNodeSize.height)
            .background {
                shape
                    .fill(LinearGradient(colors: [FactoryColor.accent, FactoryColor.accentDeep],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: FactoryColor.accent.opacity(0.28), radius: 12, x: 0, y: 6)
            }
            .overlay { shape.strokeBorderFallback(.white.opacity(0.36)) }
            .contentShape(shape)
            .scaleEffect(scale)
            .position(project(position))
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
                        .disabled(map.draft == nil && (!map.canDraft || workspace.aiBusy))
                }
            }
        }
        .font(.callout)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(FactoryColor.line) }
        .shadow(color: FactoryColor.ink.opacity(0.10), radius: 9, x: 0, y: 3)
        .padding(17)
    }
}

private struct QuestionBlob: View {
    let question: Question
    let map: DecisionMap
    let expanded: Bool
    let hovered: Bool
    let fill: Color
    let line: Color
    let shape: Blob
    @State private var answer = ""
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        Group {
            if map.detached.contains(question.id) {
                Button { workspace.followLink(question.id) } label: {
                    Label(question.title, systemImage: "arrow.up.right.square")
                        .font(.headline).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(shape)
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
                    Text(question.title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .multilineTextAlignment(.center).lineLimit(3)
                        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityHint(question.required ? "Required question. \(question.reason)" : "Open question")
            }
        }
        .background {
            shape
                .fill(LinearGradient(colors: [FactoryColor.paper, fill],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    shape.fill(RadialGradient(colors: [.white.opacity(0.7), .clear],
                                               center: .topLeading, startRadius: 0, endRadius: 150))
                }
                .shadow(color: line.opacity(expanded || hovered ? 0.32 : 0.20),
                        radius: expanded || hovered ? 13 : 8, x: 0, y: 5)
                .allowsHitTesting(false)
        }
        .overlay {
            shape.stroke(question.required ? Color(red: 0.70, green: 0.16, blue: 0.20) : line.opacity(hovered ? 1 : 0.62),
                          lineWidth: question.required ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(shape)
        .animation(.easeInOut(duration: 0.18), value: hovered)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(question.title)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .lineLimit(3)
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
                        if let status = workspace.followUpStatus(for: question) {
                            Text(status).font(.callout).foregroundStyle(FactoryColor.secondary)
                        } else if question.remainingFollowUpLayers > 0 && !question.exploredAnswers.contains(saved) {
                            Button("Retry follow-up questions") {
                                workspace.retryFollowUp(question, in: map.id)
                            }
                        }
                    } else if let proposal = workspace.proposal(for: question.id, in: map) {
                        Text("\(proposal.answer) · Suggested by AI").font(.callout)
                    }
                    ForEach(choices, id: \.self) { choice in
                        Button {
                            workspace.answer(question, with: choice, in: map.id)
                        } label: {
                            Text(choice)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(question.answer == choice ? FactoryColor.paper : FactoryColor.paper.opacity(0.37))
                                .overlay {
                                    Rectangle().strokeBorder(
                                        question.answer == choice ? FactoryColor.accentDeep : FactoryColor.secondary.opacity(0.42),
                                        lineWidth: question.answer == choice ? 2 : 1
                                    )
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(question.answer == choice ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .anchorPreference(key: ChoiceScrollBounds.self, value: .bounds) { $0 }
            HStack {
                TextField("Custom answer", text: $answer)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveAnswer)
                Button("Save", action: saveAnswer)
                    .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private var choices: [String] {
        var seen = Set<String>()
        return (question.choices + question.exploredAnswers + [question.answer].compactMap { $0 }).filter { seen.insert($0).inserted }
    }

    private func saveAnswer() {
        workspace.answer(question, with: answer, in: map.id)
    }
}

private struct MapBackdrop: View {
    var body: some View {
        ZStack {
            FactoryColor.canvas
            RadialGradient(colors: [FactoryColor.lavender.opacity(0.55), .clear],
                           center: .topTrailing, startRadius: 5, endRadius: 670)
            RadialGradient(colors: [FactoryColor.peach.opacity(0.36), .clear],
                           center: .bottomLeading, startRadius: 0, endRadius: 490)
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: 17.0, to: size.width, by: 23) {
                    for y in stride(from: 17.0, to: size.height, by: 23) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.45, height: 1.45))
                    }
                }
                context.fill(dots, with: .color(FactoryColor.accentDeep.opacity(0.15)))
            }
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }
}

private struct MapEmptyPrompt: View {
    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RadialGradient(colors: [FactoryColor.lavender.opacity(0.72), .clear],
                               center: .center, startRadius: 5, endRadius: 84)
                Ellipse()
                    .strokeBorder(FactoryColor.accent.opacity(0.28), lineWidth: 1)
                    .frame(width: 142, height: 66)
                    .rotationEffect(.degrees(-24))
                Ellipse()
                    .strokeBorder(FactoryColor.accent.opacity(0.18), lineWidth: 1)
                    .frame(width: 134, height: 69)
                    .rotationEffect(.degrees(25))
                Image(systemName: "sparkle")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(
                        LinearGradient(colors: [FactoryColor.accent, FactoryColor.accentDeep],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 18)
                    )
                    .rotationEffect(.degrees(-9))
                    .shadow(color: FactoryColor.accent.opacity(0.32), radius: 11, y: 5)
                orbitPoint(FactoryColor.peach, size: 12, x: -55, y: 24)
                orbitPoint(FactoryColor.sage, size: 10, x: 53, y: -29)
                orbitPoint(FactoryColor.lavender, size: 9, x: 63, y: 19)
            }
            .frame(width: 178, height: 108)
            .accessibilityHidden(true)
            Text("Double-click to add your idea")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(FactoryColor.ink)
        }
    }

    private func orbitPoint(_ color: Color, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle().fill(color)
            .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1) }
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }
}

private struct BranchCurve: Shape {
    var start: CGPoint
    var end: CGPoint
    // The layout endpoints animate independently of the continuously sampled drift.
    var startOffset: CGSize
    var endOffset: CGSize

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(start.x, start.y), .init(end.x, end.y)) }
        set {
            start = CGPoint(x: newValue.first.first, y: newValue.first.second)
            end = CGPoint(x: newValue.second.first, y: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        let a = CGPoint(x: start.x + startOffset.width, y: start.y + startOffset.height)
        let b = CGPoint(x: end.x + endOffset.width, y: end.y + endOffset.height)
        let middle = (a.x + b.x) / 2
        var path = Path()
        path.move(to: a)
        path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
        return path
    }
}

private struct ChoiceScrollBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

private struct CanvasScrollRegion: NSViewRepresentable {
    var excluded: CGRect?
    var onScroll: (CGSize) -> Void

    func makeNSView(context: Context) -> ScrollRegionView {
        ScrollRegionView()
    }

    func updateNSView(_ view: ScrollRegionView, context: Context) {
        view.excluded = excluded
        view.onScroll = onScroll
    }

    static func dismantleNSView(_ view: ScrollRegionView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class ScrollRegionView: NSView {
        var excluded: CGRect?
        var onScroll: ((CGSize) -> Void)?
        private var monitor: Any?
        private var gesturePansCanvas: Bool?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                let overCanvas = self.bounds.contains(point) && self.excluded?.contains(point) != true
                let pansCanvas: Bool
                if event.phase.isEmpty && event.momentumPhase.isEmpty {
                    pansCanvas = overCanvas
                } else {
                    if event.phase.contains(.began) || self.gesturePansCanvas == nil {
                        self.gesturePansCanvas = overCanvas
                    }
                    pansCanvas = self.gesturePansCanvas ?? overCanvas
                    if event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended) {
                        self.gesturePansCanvas = nil
                    }
                }
                guard pansCanvas else { return event }
                self.onScroll?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            gesturePansCanvas = nil
        }
    }
}

private extension Blob {
    func strokeBorderFallback(_ color: Color) -> some View {
        stroke(color, lineWidth: 1).allowsHitTesting(false)
    }
}
