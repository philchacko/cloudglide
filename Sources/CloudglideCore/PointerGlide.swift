import Foundation

/// Wall-clock schedule for moving the real pointer along a `PointerTrajectory`.
///
/// One schedule drives both the synthetic pointer events and the on-screen cursor, so the
/// position shown is always the position input is delivered to. Positions are derived from
/// elapsed time rather than frame counts: a late frame skips ahead instead of stretching the
/// motion, and every schedule ends exactly on `target`.
public struct PointerGlide: Sendable {
    /// Shortest visible travel, so short hops still read as motion instead of a jump.
    public static let minimumDuration: Double = 0.14
    /// Longest travel, so long moves never hold up the action they lead into. `PointerTrajectory`
    /// currently budgets at most 0.175 s, so this bound only matters if that budget grows.
    public static let maximumDuration: Double = 0.48
    /// Moves at or below this distance are delivered as a single event.
    public static let jumpDistance: Double = 2.0
    /// Maximum distance between the reported cursor location and the target that counts as arrived.
    public static let arrivalTolerance: Double = 1.0

    public let start: Point2D
    public let target: Point2D
    /// Travel time in seconds; zero when the pointer jumps straight to `target`.
    public let duration: Double
    private let path: PointerTrajectory?

    /// Builds a schedule from `start` to `target`.
    ///
    /// Reduce Motion, sub-threshold distances and geometry the trajectory cannot route
    /// (for example a point outside every display) all fall back to a direct jump, so a
    /// schedule always exists and always ends on `target`.
    public init(start: Point2D, target: Point2D, displays: [Rect2D], reduceMotion: Bool) {
        self.start = start
        self.target = target
        let distance = hypot(target.x - start.x, target.y - start.y)
        if !reduceMotion, distance.isFinite, distance > Self.jumpDistance,
           let path = PointerTrajectory(start: start, target: target, displays: displays),
           path.duration > 0 {
            self.path = path
            self.duration = min(Self.maximumDuration, max(Self.minimumDuration, path.duration))
        } else {
            self.path = nil
            self.duration = 0
        }
    }

    public var animates: Bool { duration > 0 }

    public func isFinished(at elapsed: Double) -> Bool {
        !(elapsed < duration)
    }

    /// Pointer position after `elapsed` seconds; exactly `target` once the glide is finished.
    public func position(at elapsed: Double) -> Point2D {
        guard let path, elapsed < duration else { return target }
        guard elapsed > 0 else { return start }
        return path.position(at: elapsed / duration * path.duration)
    }

    public static func hasArrived(_ location: Point2D, at target: Point2D) -> Bool {
        let distance = hypot(location.x - target.x, location.y - target.y)
        return distance.isFinite && distance <= arrivalTolerance
    }
}
