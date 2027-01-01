import Foundation
import simd

/// Deterministic, seekable simulation in the unit square of the jar texture.
/// Each pair is (centroid x, y, depth toward camera, leg length) and
/// (roll about Z, pitch about X, yaw about Y, palette index). Rotate X, Y, then Z.
struct PaperContents: Sendable {
    private struct Sample: Sendable {
        let time: Double
        let values: [SIMD4<Float>]
    }

    private let landing: Double
    private let samples: [Sample]

    init(seed: Int, count: Int, landing: Double, shakes: [Double], duration: Double) {
        let end = max(0, duration.isFinite ? duration : 0)
        self.landing = landing.isFinite ? max(0, landing) : .infinity
        var jar = Jar(seed: seed, count: max(1, count))
        var events = shakes.filter { $0.isFinite && $0 >= 0 && $0 <= end }
        if self.landing <= end { events.append(self.landing) }
        events.sort(by: >)

        // Integrate right up to each event, including off-grid cuts. Static sections only
        // need two identical endpoints, even when editing a long sequence out of order.
        var frames = [Sample(time: 0, values: jar.values)]
        var time = 0.0
        var shakeStart = -Double.infinity
        while time < end {
            while events.last == time {
                events.removeLast()
                if time == self.landing { jar.drop() }
                if shakes.contains(time) { shakeStart = time }
            }
            let until = events.last ?? end
            if jar.asleep && time - shakeStart > 0.8 {
                time = until
            } else {
                let next = min(time + 1.0 / 120, until)
                jar.step(Float(next - time), shake: Float(time - shakeStart))
                time = next
            }
            frames.append(Sample(time: time, values: jar.values))
        }
        samples = frames
    }

    func frame(at seconds: Double) -> [SIMD4<Float>] {
        let time = seconds.isNaN ? 0 : min(max(0, seconds), samples[samples.count - 1].time)
        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time <= time { lo = mid } else { hi = mid }
        }
        let a = samples[lo]
        let b = samples[hi]
        var result = a.values
        if time > a.time {
            let fraction = Float((time - a.time) / (b.time - a.time))
            for i in result.indices { result[i] += (b.values[i] - result[i]) * fraction }
        }
        if time < landing { result[0].w = 0 }
        return result
    }
}

private typealias Vec = SIMD3<Float>

private struct PaperRandom {
    var state: UInt64

    mutating func sample(_ low: Float, _ high: Float) -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return low + (high - low) * Float(state >> 40) / 16_777_216
    }
}

/// The local dimensions below refer to a square, transparent glass cutout, including its transparent margin.
/// Simulate in a round jar, then project the front of the base a little lower than the back.
private struct Jar {
    private var pieces: [Scrap]
    private var start = 1
    private var quiet: Float = 0
    private var undisturbed = false
    private(set) var asleep = false

    init(seed: Int, count: Int) {
        var rng = PaperRandom(state: UInt64(truncatingIfNeeded: seed))
        pieces = [Scrap(position: Vec(0.5, 0.096, 0), angles: Vec(.pi / 2, 0, 0), side: 0.145, tint: 0, phase: 0.7)]
        for i in 0..<(count - 1) {
            let x = 0.5 + (Float(i % 6) - 2.5) * 0.098 + rng.sample(-0.023, 0.023)
            let y = 0.63 - Float(i / 6 % 4) * 0.107 + rng.sample(-0.025, 0.025)
            let z = rng.sample(-0.105, 0.105) + (i / 6 % 2 == 0 ? 0.044 : -0.044)
            pieces.append(
                Scrap(
                    position: Vec(x, y, z),
                    angles: Vec(rng.sample(-3, 3), rng.sample(-0.7, 0.7), rng.sample(-0.5, 0.5)),
                    side: rng.sample(0.082, 0.115), tint: Float(i % 5 + 1), phase: rng.sample(0, 2 * .pi)))
        }
        for _ in 0..<220 where !asleep { step(1 / 120, shake: .infinity) }
        sleep()
    }

    var values: [SIMD4<Float>] {
        var result = [SIMD4<Float>]()
        result.reserveCapacity(pieces.count * 2)
        for p in pieces {
            var projected = p.position
            projected.y += 0.143 * projected.z
            result.append(SIMD4(projected, p.side))
            result.append(SIMD4(p.angles, p.tint))
        }
        return result
    }

    mutating func drop() {
        start = 0
        undisturbed = asleep
        asleep = false
        quiet = 0
        pieces[0].velocity = Vec(-0.065, 0.08, 0.52)
        pieces[0].spin = Vec(-5.3, 14.6, -1.38)
    }

    private mutating func sleep() {
        asleep = true
        for i in pieces.indices {
            pieces[i].velocity = .zero
            pieces[i].spin = .zero
        }
    }

    mutating func step(_ dt: Float, shake: Float) {
        let active = start..<pieces.count
        let shaking = shake < 0.8
        if shaking {
            asleep = false
            undisturbed = false
        }
        guard !asleep else { return }
        // Keep the existing pile asleep until the incoming paper actually hits it.
        for i in active where !undisturbed || i == 0 {
            pieces[i].advance(dt, shake: shake)
        }
        for _ in 0..<4 {
            for i in active {
                var p = pieces[i]
                for j in (i + 1)..<pieces.count { p.collide(with: &pieces[j]) }
                p.contain()
                pieces[i] = p
                if undisturbed {
                    if !p.contact { return }
                    undisturbed = false
                }
            }
        }
        let still =
            !shaking
            && active.allSatisfy {
                simd_length_squared(pieces[$0].velocity) < 0.0225 && simd_length_squared(pieces[$0].spin) < 0.64
            }
        quiet = still ? quiet + dt : 0
        if quiet > 0.17 { sleep() }
    }
}

private struct Scrap {
    var position: Vec
    var angles: Vec
    let side: Float
    let tint: Float
    let phase: Float
    var velocity = Vec.zero
    var spin = Vec.zero
    private var corners = (Vec.zero, Vec.zero, Vec.zero)
    private(set) var contact = false
    private var entered = false
    private var time: Float = 0
    private var lift: Float = 0

    init(position: Vec, angles: Vec, side: Float, tint: Float, phase: Float) {
        self.position = position
        self.angles = angles
        self.side = side
        self.tint = tint
        self.phase = phase
        self.entered = tint != 0
    }

    mutating func advance(_ dt: Float, shake: Float) {
        time += dt
        if shake < 0.8 {
            // Three strokes. Only supported corners receive the full launch impulse on
            // a reversal. The air still moves the loose scraps sideways between strokes.
            let beat = floor(shake / 0.305)
            let t = shake - beat * 0.305
            let gust = sin(phase + 2.4 * beat + time * 1.3)
            if t < dt {
                lift = (contact && position.y > 0.53) || position.y > 0.63 ? 1 : 0.07
            }
            if t < 0.112 {
                let pulse = (1 - cos(t * 2 * .pi / 0.112)) * dt / 0.112
                let kick = pulse * lift * (beat == 0 ? 1 : 0.83)
                velocity.y -= (3.04 + 0.92 * gust) * kick
                velocity.x += gust * kick
                velocity.z += cos(phase + beat) * kick * 0.95
                spin += Vec(9 * gust, 17 * cos(phase + beat), -13 * gust) * kick
            }
            let stroke = sin(shake * .pi / 0.8)
            velocity.x += dt * stroke * (27 + 7 * gust) * cos(18.3 * shake)
            velocity.z += dt * stroke * (11 + 3 * gust) * sin(17 * shake)
        }
        let fall = max(0, min(1, velocity.y * 1.6))
        let wave = sin(phase + time * 10)
        let broadside = abs(cos(angles.y) * cos(angles.z))
        let flutter = fall * (0.33 + broadside)
        velocity += Vec(1.8 * wave * flutter, 5.3, 0.85 * cos(phase + time * 8) * flutter) * dt
        let drag: Float = 0.78 + fall * (0.61 + 1.42 * broadside + (tint == 0 ? 1.72 : 0))
        velocity *= expf(-dt * drag)
        position += velocity * dt
        if position.y > 0.24 { entered = true }
        spin.x += 9 * wave * flutter * dt
        if !contact {
            // A travelling sheet nearing a stall catches air and tumbles back broadside.
            for axis in 1...2 where abs(spin[axis]) < 4 && abs(cos(angles[axis])) < 0.55 {
                spin[axis] += 23 * dt * nearest(-angles[axis], period: .pi)
            }
        }
        spin *= exp(-dt * (contact ? 8.5 : 1.17))
        angles += spin * dt
        if contact && simd_length_squared(velocity) < 0.08 {
            // A soft fold usually rests along a long edge, tilted against its neighbours.
            // Keep angles unwrapped so successive samples never rewind an entire flip.
            let pitch = nearest(0.44 * cos(phase) - angles.y, period: .pi)
            let yaw = nearest(0.33 * sin(phase * 2) - angles.z, period: .pi)
            let u: Float = cos(angles.z + yaw) > 0 ? 1 : -1
            let v: Float = cos(angles.y + pitch) > 0 ? 1 : -1
            let roll = angles.x - 0.18 * sin(phase)
            var delta = nearest(atan2(u, v) - roll)
            for edge in [v > 0 ? Float.pi : 0, -u * .pi / 2] {
                let candidate = nearest(edge - roll)
                if abs(candidate) < abs(delta) { delta = candidate }
            }
            angles += Vec(delta, pitch, yaw) * (1 - expf(-12 * dt))
        }
        contact = false
        let cr = cos(angles.x)
        let sr = sin(angles.x)
        let cx = cos(angles.y)
        let sx = sin(angles.y)
        let cy = cos(angles.z)
        let sy = sin(angles.z)
        let u = Vec(cy * cr, cy * sr, -sy) * side
        let v = Vec(sx * sy * cr - cx * sr, sx * sy * sr + cx * cr, sx * cy) * side
        let corner = -(u + v) / 3
        corners = (corner, corner + u, corner + v)
    }

    private func nearest(_ angle: Float, period: Float = 2 * .pi) -> Float {
        angle - (angle / period).rounded() * period
    }

    /// Soft, curled-paper cores. The first contact spreads across the fold in depth
    /// and lets the triangular tips overlap. Mass scales with the area of the paper.
    mutating func collide(with other: inout Scrap) {
        let span = (side + other.side) * 0.485
        let delta = position - other.position
        guard abs(delta.x) < span, abs(delta.y) < span else { return }
        let normal = Vec(delta.x, delta.y, delta.z * 0.19)
        let r2 = simd_dot(normal, delta)
        guard r2 < span * span, r2 > 0 else { return }
        let r = sqrt(r2)
        let axis = simd_normalize(normal)
        let share = other.side * other.side / (side * side + other.side * other.side)
        let push = axis * ((span - r) * 0.84)
        position += push * share
        other.position -= push * (1 - share)
        contact = true
        other.contact = true
        let relative = velocity - other.velocity
        let closing = -simd_dot(relative, axis)
        guard closing > 0 else { return }
        let slip = relative + axis * closing
        let friction = slip * min(0.45, 0.47 * closing / max(0.001, simd_length(slip)))
        let impulse = axis * (closing * (closing > 0.42 ? 1.18 : 1)) - friction
        velocity += impulse * share
        other.velocity -= impulse * (1 - share)
        if closing > 0.25 {
            let torque = simd_cross(axis, friction)
            let rotation = Vec(torque.z, torque.x, torque.y) * 11
            spin += rotation * share
            other.spin += rotation * (1 - share)
        }
    }

    mutating func contain() {
        wall(corners.0)
        wall(corners.1)
        wall(corners.2)
    }

    private mutating func wall(_ corner: Vec) {
        let point = position + corner
        let relative = Vec(point.x - 0.5, 0, point.z)
        let radius = sqrt(relative.x * relative.x + 1.52 * relative.z * relative.z)
        let t = min(1, max(0, (point.y - 0.197) / 0.16))
        let width = 0.271 + 0.12 * t * t * (3 - 2 * t)
        if radius > width {
            let slope = 4.5 * t * (1 - t)
            let outward = Vec(relative.x / radius, -slope, 1.52 * relative.z / radius)
            bounce(outward, distance: radius - width)
        }
        let base: Float = 0.84 - 0.17 * relative.x * relative.x - 0.04 * relative.z * relative.z
        if point.y > base {
            bounce(Vec(0.34 * relative.x, 1, 0.08 * relative.z), distance: point.y - base)
        } else if entered && point.y < 0.11 {
            bounce(Vec(0, -1, 0), distance: 0.11 - point.y)
        }
    }

    private mutating func bounce(_ outward: Vec, distance: Float) {
        let axis = simd_normalize(outward)
        position -= outward * (distance / simd_length_squared(outward))
        contact = true
        let speed = simd_dot(velocity, axis)
        guard speed > 0 else { return }
        let slip = velocity - axis * speed
        let friction = min(0.5, 0.61 * speed / max(0.001, simd_length(slip)))
        velocity -= axis * (speed * (speed > 0.42 ? 1.24 : 1)) + slip * friction
        if speed > 0.25 {
            let torque = simd_cross(axis, slip)
            spin = spin * 0.68 - Vec(torque.z, torque.x, torque.y) * (friction * 8)
        }
    }
}
