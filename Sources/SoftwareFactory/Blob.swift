import SwiftUI

struct Blob: Shape {
    var contour: CGSize = .zero

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let organic = min(1, max(0, (180 - rect.height) / 96))
        let a = contour.width
        let b = contour.height
        // Keep the two horizontal attachment points fixed as the rest of the edge changes.
        let compact: [CGPoint] = [
            CGPoint(x: 0.978, y: 0.50),
            CGPoint(x: 0.83 + 0.04 * a, y: 0.87 - 0.10 * b),
            CGPoint(x: 0.45 + 0.10 * b, y: 0.94 + 0.04 * a),
            CGPoint(x: 0.16 + 0.034 * b, y: 0.84 + 0.085 * a),
            CGPoint(x: 0.022, y: 0.50),
            CGPoint(x: 0.16 + 0.045 * a, y: 0.15 - 0.08 * a),
            CGPoint(x: 0.53 - 0.10 * b, y: 0.067 + 0.045 * b),
            CGPoint(x: 0.84 + 0.035 * a, y: 0.19 + 0.09 * b)
        ]
        let expanded: [CGPoint] = [
            CGPoint(x: 0.978, y: 0.50), CGPoint(x: 0.90, y: 0.96),
            CGPoint(x: 0.50, y: 0.985), CGPoint(x: 0.10, y: 0.96),
            CGPoint(x: 0.022, y: 0.50), CGPoint(x: 0.10, y: 0.04),
            CGPoint(x: 0.50, y: 0.015), CGPoint(x: 0.90, y: 0.04)
        ]
        let vertices = zip(expanded, compact).map { rest, mobile in
            CGPoint(x: rect.minX + (rest.x + (mobile.x - rest.x) * organic) * rect.width,
                    y: rect.minY + (rest.y + (mobile.y - rest.y) * organic) * rect.height)
        }

        var path = Path()
        path.move(to: vertices[0])
        let count = vertices.count
        for index in vertices.indices {
            let previous = vertices[(index + count - 1) % count]
            let start = vertices[index]
            let end = vertices[(index + 1) % count]
            let next = vertices[(index + 2) % count]
            path.addCurve(
                to: end,
                control1: bounded(CGPoint(x: start.x + (end.x - previous.x) / 6,
                                          y: start.y + (end.y - previous.y) / 6), in: rect),
                control2: bounded(CGPoint(x: end.x - (next.x - start.x) / 6,
                                          y: end.y - (next.y - start.y) / 6), in: rect)
            )
        }
        path.closeSubpath()
        return path
    }

    private func bounded(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: min(rect.maxX, max(rect.minX, point.x)),
                y: min(rect.maxY, max(rect.minY, point.y)))
    }
}
