#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public enum GestureAction: Equatable {
    case move(CGPoint)
    case down(CGPoint, clicks: Int)
    case drag(CGPoint, clicks: Int)
    case up(CGPoint, clicks: Int)
    case rightClick(CGPoint)
    /// Content moves with the fingers: a positive dy moves it down.
    case scroll(at: CGPoint, dx: Double, dy: Double)
}

/// Turns fingers into mouse actions, in points relative to the display's top left corner.
///
/// One finger: tap to click, move to drag. Two fingers: move to scroll, tap to right-click.
/// The mouse button goes down only once the first finger moves or lifts, because until then a
/// second finger may still make it a scroll.
public struct GestureMapper {
    private enum State {
        case idle
        case pending(id: Int, start: CGPoint)
        case dragging(id: Int, last: CGPoint, clicks: Int)
        case twoFingers(start: CGPoint, last: CGPoint, ids: Set<Int>, moved: Bool)
        case waitingForLift
    }

    private let size: CGSize
    private let slop: Double
    private let doubleClickInterval: TimeInterval = 0.5
    private var state = State.idle
    private var lastClick: (point: CGPoint, time: TimeInterval, clicks: Int)?

    public init(size: CGSize, slop: Double = 8) {
        self.size = size
        self.slop = slop
    }

    public mutating func update(touches: [Touch], cancelled: Bool = false, now: TimeInterval) -> [GestureAction] {
        switch state {
        case .idle:
            guard let first = touches.first else { return [] }
            guard touches.count == 1 else { return beginTwoFingers(touches) }
            state = .pending(id: first.id, start: point(first))
            return [.move(point(first))]

        case let .pending(id, start):
            if touches.isEmpty {
                state = .idle
                if cancelled { return [] }
                let clicks = registerClick(at: start, now: now)
                return [.down(start, clicks: clicks), .up(start, clicks: clicks)]
            }
            if touches.count > 1 { return beginTwoFingers(touches) }
            guard let touch = touches.first(where: { $0.id == id }) else {
                state = .waitingForLift
                return []
            }
            let p = point(touch)
            guard distance(p, start) > slop else { return [] }
            let clicks = registerClick(at: start, now: now)
            state = .dragging(id: id, last: p, clicks: clicks)
            return [.down(start, clicks: clicks), .drag(p, clicks: clicks)]

        case let .dragging(id, last, clicks):
            guard let touch = touches.first(where: { $0.id == id }) else {
                state = touches.isEmpty ? .idle : .waitingForLift
                return [.up(last, clicks: clicks)]
            }
            let p = point(touch)
            guard p != last else { return [] }
            state = .dragging(id: id, last: p, clicks: clicks)
            return [.drag(p, clicks: clicks)]

        case let .twoFingers(start, last, ids, moved):
            if touches.isEmpty {
                state = .idle
                return moved || cancelled ? [] : [.rightClick(start)]
            }
            let nowIds = Set(touches.map(\.id))
            let center = centroid(touches)
            // A finger came or went, which moves the centre without anyone scrolling.
            guard nowIds == ids, touches.count > 1 else {
                state = .twoFingers(start: start, last: center, ids: nowIds, moved: moved)
                return []
            }
            guard moved || distance(center, last) > slop else { return [] }
            state = .twoFingers(start: start, last: center, ids: ids, moved: true)
            guard center != last else { return [] }
            return [.scroll(at: start, dx: center.x - last.x, dy: center.y - last.y)]

        case .waitingForLift:
            if touches.isEmpty { state = .idle }
            return []
        }
    }

    private mutating func beginTwoFingers(_ touches: [Touch]) -> [GestureAction] {
        let center = centroid(touches)
        state = .twoFingers(start: center, last: center, ids: Set(touches.map(\.id)), moved: false)
        return []
    }

    private mutating func registerClick(at p: CGPoint, now: TimeInterval) -> Int {
        var clicks = 1
        if let last = lastClick, now - last.time <= doubleClickInterval, distance(last.point, p) <= slop * 3 {
            clicks = last.clicks % 3 + 1
        }
        lastClick = (p, now, clicks)
        return clicks
    }

    private func point(_ t: Touch) -> CGPoint {
        CGPoint(x: t.x * size.width, y: t.y * size.height)
    }

    private func centroid(_ touches: [Touch]) -> CGPoint {
        let points = touches.map(point)
        let n = Double(points.count)
        return CGPoint(x: points.reduce(0) { $0 + $1.x } / n, y: points.reduce(0) { $0 + $1.y } / n)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
}
