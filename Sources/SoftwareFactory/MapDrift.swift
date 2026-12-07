import Foundation

struct MapDrift {
    private struct Pause {
        var start: Date?
        var duration: TimeInterval = 0
    }

    private let start: Date
    private var pauses: [UUID: Pause] = [:]

    init(start: Date = .now) {
        self.start = start
    }

    mutating func setPaused(_ ids: Set<UUID>, at date: Date) {
        for id in Array(pauses.keys) where !ids.contains(id) {
            if let pausedAt = pauses[id]?.start {
                pauses[id]?.duration += date.timeIntervalSince(pausedAt)
                pauses[id]?.start = nil
            }
        }
        for id in ids {
            var pause = pauses[id] ?? Pause()
            if pause.start == nil { pause.start = date }
            pauses[id] = pause
        }
    }

    func offset(for id: UUID, at date: Date) -> CGSize {
        let pause = pauses[id]
        let time = (pause?.start ?? date).timeIntervalSince(start) - (pause?.duration ?? 0)
        let phase = Double(id.uuid.0) / 256 * 2 * Double.pi
        let rate = 0.53 + Double(id.uuid.1) / 256 * 0.24
        let x = time * rate + phase
        let y = time * rate * 0.76 + phase * 1.4
        return CGSize(width: 6 * sin(x) + 2 * cos(y), height: 8 * cos(y) + 2 * sin(x))
    }
}
