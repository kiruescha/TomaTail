import Foundation

/// Kinematic movement of the head with inertia: speed changes are limited by
/// acceleration, and turning uses a critically damped angular spring so
/// direction changes are smooth instead of snapping.
public struct Locomotion: Sendable {
    public var position: Vec2
    public var heading: Double
    public private(set) var speed: Double = 0
    public private(set) var angularVelocity: Double = 0
    /// Phase of the lateral body wave while walking (radians).
    public private(set) var gaitPhase: Double = 0

    public init(position: Vec2, heading: Double) {
        self.position = position
        self.heading = heading
    }

    public var forward: Vec2 { Vec2.fromAngle(heading) }
    public var velocity: Vec2 { forward * speed }

    /// - Parameters:
    ///   - target: point to move to, or nil to come to a stop.
    ///   - cruiseSpeed: desired speed in points per second.
    ///   - length: body length (for scaling distances).
    ///   - face: with no target, a heading to turn toward on the spot.
    ///   - waveGain: scales the lateral body wave (more when running).
    ///   - maxTurnRate: turning speed limit (rad/s); low for a deliberate crawl.
    ///   - accelScale: multiplies acceleration and braking (quick darts and lunges).
    /// - Returns: true once the target is reached (or when there is none and the gecko stopped).
    @discardableResult
    public mutating func update(dt: Double, target: Vec2?, cruiseSpeed: Double, length: Double,
                                face: Double? = nil, waveGain: Double = 1, maxTurnRate: Double = 7,
                                accelScale: Double = 1) -> Bool {
        var desiredSpeed = 0.0
        var desiredHeading = target == nil ? (face ?? heading) : heading
        var arrived = target == nil && speed < 1

        if let target {
            let toTarget = target - position
            let dist = toTarget.length
            if dist < 0.06 * length {
                arrived = speed < 0.3 * length
            } else {
                desiredHeading = toTarget.angle
                let turn = abs(GMath.wrapAngle(desiredHeading - heading))
                // Slow down to arrive, and to turn sharply.
                // The floor keeps the final approach from crawling: the ramp alone
                // reaches ~0 just outside the arrival radius, so the gecko used to
                // spend several seconds creeping over the last few points.
                // The braking distance scales with speed, so a slow crawl doesn't
                // spend its whole (short) trip slowing down.
                let arrival = max(0.12, GMath.smoothstep(0.02 * length, 0.15 * length + cruiseSpeed * 0.55 / accelScale, dist))
                let alignment = GMath.clamp(cos(turn), 0, 1)
                desiredSpeed = cruiseSpeed * arrival * (0.15 + 0.85 * alignment * alignment)
            }
        }

        // Lateral undulation: lizards bend side to side as they walk.
        let speedFactor = GMath.clamp(speed / (1.5 * length), 0, 1)
        gaitPhase += dt * speed / (0.32 * length) * .pi
        let wobble = sin(gaitPhase) * 0.16 * waveGain * speedFactor

        // Critically damped spring toward the desired heading. Stiffer when
        // moving fast so dashes stay straight; still able to pivot in place.
        let error = GMath.wrapAngle(desiredHeading + wobble - heading)
        let omega0 = GMath.lerp(7.0, 11.0, speedFactor)
        angularVelocity += (omega0 * omega0 * error - 2 * omega0 * angularVelocity) * dt
        angularVelocity = GMath.clamp(angularVelocity, -maxTurnRate, maxTurnRate)
        heading = GMath.wrapAngle(heading + angularVelocity * dt)

        // Acceleration-limited speed: quick starts, slightly quicker stops.
        let accel = (desiredSpeed > speed ? 9.0 : 14.0) * length * accelScale
        let delta = GMath.clamp(desiredSpeed - speed, -accel * dt, accel * dt)
        speed = max(0, speed + delta)
        position += forward * (speed * dt)
        return arrived
    }

    /// Hard stop, used when the gecko is placed somewhere new.
    public mutating func halt() {
        speed = 0
        angularVelocity = 0
    }
}
