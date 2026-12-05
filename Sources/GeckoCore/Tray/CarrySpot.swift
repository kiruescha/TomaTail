import Foundation

/// Where a pet carries the things it holds as a copy tray (files and pictures
/// dropped on it): a point on its back, the direction its body points there,
/// and how big the carried stack should be drawn.
public struct CarrySpot: Sendable, Equatable {
    /// World position of the middle of the stack.
    public var point: Vec2
    /// Direction of the body at that point (radians, world space, y up).
    public var angle: Double
    /// Side of one carried card, in points.
    public var size: Double
    /// Radius around `point` that takes a drop while something is dragged.
    public var dropRadius: Double

    public init(point: Vec2, angle: Double, size: Double, dropRadius: Double) {
        self.point = point
        self.angle = angle
        self.size = size
        self.dropRadius = dropRadius
    }

    /// The spot on the shoulders of a body described by `pose` (the gecko and
    /// the chameleon): a little behind the front legs, where a backpack sits.
    public static func onBack(of pose: GeckoPose, at t: Double = 0.3) -> CarrySpot {
        let L = pose.length
        let body = pose.body
        guard body.count > 2 else {
            return CarrySpot(point: .zero, angle: pose.heading.angle, size: 0.27 * L, dropRadius: 0.7 * L)
        }
        func sample(_ t: Double) -> Vec2 {
            body.min { abs($0.t - t) < abs($1.t - t) }!.point
        }
        let p = sample(t)
        let along = sample(max(0, t - 0.06)) - sample(min(1, t + 0.06))
        let angle = along.length > 1e-6 ? along.angle : pose.heading.angle
        return CarrySpot(point: p, angle: angle, size: 0.27 * L, dropRadius: 0.72 * L)
    }
}

public extension Pet {
    /// Where this pet carries its tray. Pets on the gecko's simulation carry
    /// it on their back; any other pet holds it at its focus point.
    var carrySpot: CarrySpot {
        if let corgi = self as? CorgiPet {
            // On his back, between the shoulders and the rump.
            let L = corgi.mammalPose.length
            let back = corgi.back
            return CarrySpot(point: back.point, angle: back.angle, size: 0.3 * L, dropRadius: 0.75 * L)
        }
        if let sim = (self as? SimulatedPet)?.simulation {
            var spot = CarrySpot.onBack(of: sim.pose())
            if let chameleon = self as? ChameleonPet { spot.point = spot.point + chameleon.look.rock }
            return spot
        }
        return CarrySpot(point: focus, angle: 0, size: 36, dropRadius: 70)
    }
}
