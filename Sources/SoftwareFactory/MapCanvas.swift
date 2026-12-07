import AppKit
import FactoryCore
import SwiftUI

private struct MapNode: Identifiable {
    let question: Question
    let parent: UUID?
    let depth: Int
    var position: CGPoint
    var width: CGFloat = 218
    var height: CGFloat = 78
    let palette: Int
    var id: UUID { question.id }
}

private struct MapLayout {
    private(set) var nodes: [MapNode] = []
    private var lane: CGFloat = 0

    init(map: DecisionMap, expanded: UUID?) {
        let questions = map.visibleQuestions
        let root = CGPoint(x: map.rootX, y: map.rootY)
        let children = Dictionary(grouping: questions, by: \.parent)
        if let branch = questions.first(where: { $0.id == map.rootQuestion }) {
            let y = place(branch, parent: nil, depth: 0, rootX: root.x, color: 0, children: children)
            shift(by: root.y - y)
        } else {
            for (index, question) in (children[nil] ?? []).enumerated() {
                _ = place(question, parent: nil, depth: 1, rootX: root.x, color: index % 3, children: children)
            }
            if let top = nodes.map(\.position.y).min(), let bottom = nodes.map(\.position.y).max() {
                shift(by: root.y - (top + bottom) / 2)
            }
        }
        if let index = nodes.firstIndex(where: { $0.id == expanded }) {
            expand(index)
        }
    }

    private mutating func place(_ question: Question, parent: UUID?, depth: Int, rootX: CGFloat, color: Int,
                                children: [UUID?: [Question]]) -> CGFloat {
        let descendants = children[question.id] ?? []
        let y: CGFloat
        if descendants.isEmpty {
            y = lane
            lane += 106
        } else {
            var positions: [CGFloat] = []
            for child in descendants {
                positions.append(place(child, parent: question.id, depth: depth + 1,
                                       rootX: rootX, color: color, children: children))
            }
            y = ((positions.first ?? lane) + (positions.last ?? lane)) / 2
        }
        nodes.append(MapNode(question: question, parent: parent, depth: depth,
                             position: CGPoint(x: rootX + CGFloat(depth) * 295, y: y), palette: color))
        return y
    }

    private mutating func shift(by offset: CGFloat) {
        for index in nodes.indices {
            nodes[index].position.y += offset
        }
    }

    private mutating func expand(_ selected: Int) {
        nodes[selected].width = 290
        nodes[selected].height = 315
        let column = nodes.indices.filter { nodes[$0].depth == nodes[selected].depth }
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
            canvas(size: area.size)
                .overlay(alignment: .topLeading) { backButton }
                .overlay(alignment: .bottomLeading) { controls }
                .onAppear {
                    if map.rootQuestion != nil {
                        pan = CGSize(width: 150 - CGFloat(map.rootX), height: area.size.height / 2 - CGFloat(map.rootY))
                    }
                    centerQuestion(workspace.openedQuestion, in: area.size)
                }
                .onChange(of: workspace.openedQuestion) { _, question in
                    centerQuestion(question, in: area.size)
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
        return ZStack(alignment: .topLeading) {
            canvasBackground
            if map.idea.isEmpty && !enteringIdea {
                Text("Double-click to add your idea")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(FactoryColor.secondary)
                    .position(x: size.width / 2, y: size.height / 2)
                    .allowsHitTesting(false)
            }
            connectors(layout.nodes)
            if map.rootQuestion == nil && (!map.idea.isEmpty || enteringIdea) { root }
            ForEach(layout.nodes) { node in
                questionNode(node, parent: layout.nodes.first { $0.id == node.parent })
            }
        }
        .background {
            CanvasScrollRegion(excluded: layout.nodes.first(where: { $0.id == workspace.openedQuestion })
                .map { node in
                    let center = project(node.position)
                    let width = node.width * scale
                    let height = node.height * scale
                    return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
                }) { delta in
                    pan.width += delta.width
                    pan.height += delta.height
                }
        }
        .contentShape(Rectangle())
        .gesture(zoomGesture)
        .clipped()
    }

    private var canvasBackground: some View {
        FactoryColor.canvas
            .contentShape(Rectangle())
            .simultaneousGesture(panGesture)
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                guard map.idea.isEmpty else { return }
                workspace.placeRoot(on: map.id, x: Double((tap.location.x - pan.width) / scale),
                                    y: Double((tap.location.y - pan.height) / scale))
                enteringIdea = true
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

    private func questionNode(_ node: MapNode, parent: MapNode?) -> some View {
        let x = parent?.position.x ?? CGFloat(map.rootX)
        let y = parent?.position.y ?? CGFloat(map.rootY)
        let offset = CGSize(width: (x - node.position.x) * scale, height: (y - node.position.y) * scale)
        let expanded = workspace.openedQuestion == node.id
        let fill = FactoryColor.branchFills[node.palette]
        let transition = AnyTransition.modifier(
            active: BranchBirth(progress: 0, offset: offset, fill: fill),
            identity: BranchBirth(progress: 1, offset: offset, fill: fill)
        )
        return QuestionBlob(question: node.question, map: map, expanded: expanded,
                            fill: fill, line: FactoryColor.branchLines[node.palette])
            .frame(width: node.width, height: node.height)
            .scaleEffect(scale)
            .position(project(node.position))
            .transition(reduceMotion ? .identity : transition)
            .zIndex(expanded ? 1 : 0)
    }

    private func centerQuestion(_ question: UUID?, in size: CGSize) {
        guard let question,
              let item = MapLayout(map: map, expanded: question).nodes.first(where: { $0.id == question }) else { return }
        let point = project(item.position)
        if point.x < 150 || point.x > size.width - 150 || point.y < 160 || point.y > size.height - 160 {
            withAnimation(.easeInOut(duration: 0.28)) {
                pan = CGSize(width: size.width / 2 - item.position.x * scale,
                             height: size.height / 2 - item.position.y * scale)
            }
        }
    }

    private func project(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * scale + pan.width + drag.width,
                y: point.y * scale + pan.height + drag.height)
    }

    private func connectors(_ nodes: [MapNode]) -> some View {
        ForEach(nodes) { node in
            if node.id != map.rootQuestion {
                let parent = nodes.first { $0.id == node.parent }
                let start = parent.map { CGPoint(x: $0.position.x + $0.width / 2 - 5, y: $0.position.y) }
                    ?? CGPoint(x: map.rootX + 94, y: map.rootY)
                let end = CGPoint(x: node.position.x - node.width / 2 + 4, y: node.position.y)
                BranchCurve(start: project(start), end: project(end))
                    .stroke(FactoryColor.branchLines[node.palette], lineWidth: 2 * scale)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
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
                        .contentShape(Blob())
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
                        .contentShape(Blob())
                }
                .buttonStyle(.plain)
                .accessibilityHint(question.required ? "Required question. \(question.reason)" : "Open question")
            }
        }
        .background(fill, in: Blob())
        .overlay {
            Blob().stroke(question.required ? Color(red: 0.70, green: 0.16, blue: 0.20) : line.opacity(0.55),
                          lineWidth: question.required ? 2 : 1)
                .allowsHitTesting(false)
        }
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
                        if let status = workspace.followUpStatus(for: question) {
                            Text(status).font(.callout).foregroundStyle(FactoryColor.secondary)
                        } else if !question.exploredAnswers.contains(saved) {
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
                                .background(question.answer == choice ? FactoryColor.paper : .clear)
                                .overlay {
                                    Rectangle().strokeBorder(
                                        question.answer == choice ? FactoryColor.ink : FactoryColor.secondary,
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

private struct BranchCurve: Shape {
    var start: CGPoint
    var end: CGPoint

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(start.x, start.y), .init(end.x, end.y)) }
        set {
            start = CGPoint(x: newValue.first.first, y: newValue.first.second)
            end = CGPoint(x: newValue.second.first, y: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        let middle = (start.x + end.x) / 2
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
        return path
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

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point), self.excluded?.contains(point) != true else { return event }
                self.onScroll?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

private extension Blob {
    func strokeBorderFallback(_ color: Color) -> some View {
        stroke(color, lineWidth: 1).allowsHitTesting(false)
    }
}
