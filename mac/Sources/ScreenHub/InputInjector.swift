import CoreGraphics
import ScreenHubCore

/// Posts mouse events on one display. Without the Accessibility permission macOS ignores them.
final class InputInjector {
    private let displayID: CGDirectDisplayID
    private let size: CGSize
    private let source = CGEventSource(stateID: .hidSystemState)

    /// `size` is the space of the incoming points.
    init(displayID: CGDirectDisplayID, size: CGSize) {
        self.displayID = displayID
        self.size = size
    }

    func perform(_ action: GestureAction) {
        switch action {
        case let .move(p):
            mouse(.mouseMoved, at: p)
        case let .down(p, clicks):
            mouse(.leftMouseDown, at: p, clicks: clicks)
        case let .drag(p, clicks):
            mouse(.leftMouseDragged, at: p, clicks: clicks)
        case let .up(p, clicks):
            mouse(.leftMouseUp, at: p, clicks: clicks)
        case let .rightClick(p):
            mouse(.rightMouseDown, at: p, button: .right, clicks: 1)
            mouse(.rightMouseUp, at: p, button: .right, clicks: 1)
        case let .scroll(p, dx, dy):
            // Scrolling goes to the window under the pointer.
            mouse(.mouseMoved, at: p)
            CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                    wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)?.post(tap: .cghidEventTap)
        }
    }

    private func mouse(_ type: CGEventType, at p: CGPoint, button: CGMouseButton = .left, clicks: Int = 0) {
        // Read every time, because the user may move the display or change its resolution.
        let bounds = CGDisplayBounds(displayID)
        let location = CGPoint(
            x: min(bounds.minX + p.x / size.width * bounds.width, bounds.maxX - 1),
            y: min(bounds.minY + p.y / size.height * bounds.height, bounds.maxY - 1))
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        event.post(tap: .cghidEventTap)
    }
}
