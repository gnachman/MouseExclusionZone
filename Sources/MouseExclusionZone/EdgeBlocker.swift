import AppKit
import CoreGraphics

// C-compatible trampoline. It runs on the main run loop (the tap source is added
// to the main run loop), so we can safely hop back to the EdgeBlocker instance.
private func eventTapCallback(proxy: CGEventTapProxy,
                             type: CGEventType,
                             event: CGEvent,
                             refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let blocker = Unmanaged<EdgeBlocker>.fromOpaque(refcon).takeUnretainedValue()
    return blocker.handle(type: type, event: event)
}

/// Installs a session-level event tap that clamps the cursor so it can never
/// reach the bottom edge of the non-main displays. This stops macOS from
/// relocating the Dock to whichever display the cursor pressed against, which in
/// turn avoids the "Dock won't move back to the main display" bug.
final class EdgeBlocker {
    /// One blockable display, in global top-left-origin coordinates (the same
    /// space CGEvent locations and CGDisplayBounds use).
    private struct BlockedEdge {
        let minX: CGFloat
        let maxX: CGFloat
        let minY: CGFloat
        let bottomY: CGFloat          // == CGDisplayBounds.maxY
        let exposedRanges: [ClosedRange<CGFloat>]  // x spans with no display directly below
    }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var blockedEdges: [BlockedEdge] = []

    // Tracks whether the previous event was clamped, so we can log clamp
    // engage/release transitions instead of every single mouse-moved event.
    private var clampingActive = false

    /// Points to reserve above the bottom of each blocked display. The cursor is
    /// clamped to `bottomY - edgeInset`. Must be >= 2 to actually forbid the
    /// bottom pixel row (the cursor's normal maximum is already bottomY - 1).
    var edgeInset: CGFloat = 2 {
        didSet { recomputeBlockedEdges() }
    }

    /// Whether clamping is currently active. The tap stays installed either way;
    /// this just gates whether we modify events.
    private(set) var isRunning = false

    // MARK: Lifecycle

    /// Installs the tap if needed and begins clamping. Returns false if the tap
    /// could not be created (almost always missing Accessibility permission).
    @discardableResult
    func start() -> Bool {
        if eventTap == nil {
            let mask: CGEventMask =
                (1 << CGEventType.mouseMoved.rawValue) |
                (1 << CGEventType.leftMouseDragged.rawValue) |
                (1 << CGEventType.rightMouseDragged.rawValue) |
                (1 << CGEventType.otherMouseDragged.rawValue)
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                              place: .headInsertEventTap,
                                              options: .defaultTap,
                                              eventsOfInterest: mask,
                                              callback: eventTapCallback,
                                              userInfo: selfPtr) else {
                MEZLog.log("tap creation FAILED (Accessibility not granted?)")
                return false
            }
            eventTap = tap
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            MEZLog.log("event tap created")
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        recomputeBlockedEdges()
        isRunning = true
        MEZLog.log("blocking STARTED (edgeInset=%.0f)", edgeInset)
        return true
    }

    /// Stops clamping. The tap is left installed but disabled so we can resume
    /// instantly without re-prompting for permission.
    func stop() {
        isRunning = false
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        MEZLog.log("blocking STOPPED")
    }

    // MARK: Event handling

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The system disables a tap that is slow or that the user interrupts;
        // re-enable it so we keep working.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            MEZLog.log("tap disabled by system (%@); re-enabling",
                  type == .tapDisabledByTimeout ? "timeout" : "user input")
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard isRunning else { return Unmanaged.passUnretained(event) }

        let p = event.location
        var didClamp = false
        // Find the (unique) blocked display containing the cursor.
        if let edge = blockedEdges.first(where: {
            p.x >= $0.minX && p.x < $0.maxX && p.y >= $0.minY && p.y < $0.bottomY
        }) {
            let limit = edge.bottomY - edgeInset
            if p.y > limit, edge.exposedRanges.contains(where: { $0.contains(p.x) }) {
                var np = p
                np.y = limit
                event.location = np
                didClamp = true
            }
        }
        // CRITICAL: this callback runs inline in the WindowServer's serialized
        // event-delivery path. Logging on every event backs up the whole HID
        // queue and freezes mouse AND keyboard, so log only the rare clamp
        // engage/release transitions, never per event.
        if didClamp != clampingActive {
            MEZLog.log(didClamp ? "clamp engaged at (%.0f,%.0f)" : "clamp released at (%.0f,%.0f)",
                       p.x, p.y)
            clampingActive = didClamp
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: Geometry

    /// Recomputes which bottom-edge spans to block. Call on launch and whenever
    /// the display arrangement changes. We block every display except the main
    /// one, and only the x-spans of each display's bottom edge that have no other
    /// display directly below them (so vertical navigation still works).
    func recomputeBlockedEdges() {
        let main = CGMainDisplayID()
        let displays = Self.activeDisplays()
        let bounds = displays.map { ($0, CGDisplayBounds($0)) }

        var edges: [BlockedEdge] = []
        for (id, b) in bounds where id != main {
            let bottomY = b.maxY
            var covered: [(CGFloat, CGFloat)] = []
            for (otherID, ob) in bounds where otherID != id {
                // A span is navigable (leave it open) only if another display is
                // CONTIGUOUS below it, i.e. its top edge meets our bottom edge.
                // The cursor can only cross between displays whose edges touch;
                // across an arrangement gap it cannot, and macOS instead treats
                // our bottom as a Dock-triggering screen edge. The WFHD display
                // sits ~121pt above the main display, so the main display does
                // NOT cover it. Require near-exact adjacency, not "anything
                // below".
                guard abs(ob.minY - bottomY) <= 2 else { continue }
                let lo = max(b.minX, ob.minX)
                let hi = min(b.maxX, ob.maxX)
                if hi > lo { covered.append((lo, hi)) }
            }
            let exposed = Self.subtract(whole: (b.minX, b.maxX), covered: covered)
            // No exposed bottom edge means nothing to block on this display.
            guard !exposed.isEmpty else { continue }
            edges.append(BlockedEdge(minX: b.minX, maxX: b.maxX,
                                     minY: b.minY, bottomY: bottomY,
                                     exposedRanges: exposed))
        }
        blockedEdges = edges

        MEZLog.log("block plan recomputed: %d display(s), main=%u, %d blocked edge(s)",
              displays.count, main, edges.count)
        for edge in edges {
            let spans = edge.exposedRanges
                .map { String(format: "[%.0f..%.0f]", $0.lowerBound, $0.upperBound) }
                .joined(separator: " ")
            MEZLog.log("  block x=%.0f..%.0f bottomY=%.0f exposed=%@",
                  edge.minX, edge.maxX, edge.bottomY, spans)
        }
    }

    private static func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// Returns the sub-spans of `whole` not covered by any `covered` interval.
    private static func subtract(whole: (CGFloat, CGFloat),
                                 covered: [(CGFloat, CGFloat)]) -> [ClosedRange<CGFloat>] {
        var result: [ClosedRange<CGFloat>] = []
        var cursor = whole.0
        for (lo, hi) in covered.sorted(by: { $0.0 < $1.0 }) {
            let lo2 = max(lo, whole.0)
            let hi2 = min(hi, whole.1)
            guard hi2 > lo2 else { continue }
            if lo2 > cursor { result.append(cursor...lo2) }
            cursor = max(cursor, hi2)
        }
        if cursor < whole.1 { result.append(cursor...whole.1) }
        return result
    }
}
