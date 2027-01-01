import XCTest
import simd

@testable import AppShelf

final class PaperContentsTests: XCTestCase {
    func testUnsnappedEntryHasNoFadeAndTheSameSlotSurvivesEveryShake() {
        let entry = 2.00375
        let jar = PaperContents(seed: 7, count: 19, landing: entry, shakes: [0.1, 3.2, 4.8], duration: 8)
        XCTAssertEqual(jar.frame(at: 0.52)[0].w, 0)
        XCTAssertEqual(jar.frame(at: entry.nextDown)[0].w, 0)
        let p = jar.frame(at: entry)
        XCTAssertEqual(p.count, 38)
        XCTAssertEqual(p[0], SIMD4<Float>(0.5, 0.096, 0, 0.145))
        XCTAssertEqual(p[1], SIMD4<Float>(.pi / 2, 0, 0, 0))
        for i in stride(from: 2, to: p.count, by: 2) {
            XCTAssertTrue((0.082...0.115).contains(p[i].w))
            XCTAssertTrue([1, 2, 3, 4, 5].contains(p[i + 1].w))
        }
        for t in stride(from: entry, through: 8, by: 0.017) {
            XCTAssertEqual(jar.frame(at: t).map(\.w), p.map(\.w))
        }
    }

    func testDropTumblesThenTransfersMomentumToTheSleepingPile() throws {
        for seed in 1...4 {
            let entry = 0.317
            let jar = PaperContents(seed: seed, count: 19, landing: entry, shakes: [], duration: 5)
            let initial = jar.frame(at: entry)
            let halfway = jar.frame(at: entry + 0.3)
            XCTAssertTrue((0.24...0.39).contains(halfway[0].y))
            XCTAssertGreaterThan(halfway[0].z, 0.05)
            XCTAssertGreaterThan(halfway[1].y, .pi)
            XCTAssertEqual(halfway.dropFirst(2), initial.dropFirst(2))
            let touch = try XCTUnwrap(
                (1...100).first {
                    jar.frame(at: entry + Double($0) / 120).dropFirst(2) != initial.dropFirst(2)
                })
            XCTAssertEqual(Double(touch) / 120, 0.58, accuracy: 0.075)
            let resting = jar.frame(at: 5)
            XCTAssertTrue((0.55...0.83).contains(resting[0].y))
            XCTAssertEqual(resting, jar.frame(at: 4))
        }
    }

    func testShakesScatterInThreeDimensionsThenSettleAgain() {
        let jar = PaperContents(seed: 2, count: 19, landing: 8, shakes: [0.2, 10, 11.25, 14], duration: 18)
        func positions(_ t: Double) -> [SIMD4<Float>] {
            let frame = jar.frame(at: t)
            return stride(from: 2, to: frame.count, by: 2).map { frame[$0] }
        }
        let before = positions(0.2)
        XCTAssertTrue(before.allSatisfy { $0.y > 0.5 })
        let lifted = positions(0.6)
        XCTAssertGreaterThan(lifted.filter { $0.y < 0.5 }.count, 5)
        XCTAssertTrue(lifted.contains { $0.y < 0.27 })
        XCTAssertTrue(zip(before, lifted).contains { abs($0.z - $1.z) > 0.12 })
        XCTAssertTrue(zip(before, lifted).contains { abs($0.x - $1.x) > 0.12 })
        XCTAssertEqual(positions(4), positions(7.999))
        XCTAssertNotEqual(positions(11.25), positions(11.59))
        XCTAssertTrue(positions(18).allSatisfy { $0.y > 0.5 })
        XCTAssertEqual(jar.frame(at: 16.6), jar.frame(at: 18))
    }

    func testRotatedVerticesStayInsideNeckShoulderAndBaseAtFilmRate() {
        let jar = PaperContents(seed: 3, count: 19, landing: 1.15, shakes: [2.96, 4.55, 6.32], duration: 10)
        let corners: [SIMD3<Float>] = [SIMD3(-1, -1, 0) / 3, SIMD3(2, -1, 0) / 3, SIMD3(-1, 2, 0) / 3]
        var widest: Float = 0
        var nearest: Float = 0
        var bottom: Float = 0
        var top: Float = 1
        for i in 0...480 {
            let t = Double(i) / 48
            let f = jar.frame(at: t)
            for j in stride(from: 0, to: f.count, by: 2) where f[j].w > 0 {
                let p = f[j]
                let a = f[j + 1]
                let rotation =
                    simd_quatf(angle: a.x, axis: [0, 0, 1])
                    * simd_quatf(angle: a.z, axis: [0, 1, 0])
                    * simd_quatf(angle: a.y, axis: [1, 0, 0])
                for corner in corners {
                    let v = SIMD3(p.x, p.y, p.z) + rotation.act(corner * p.w)
                    let u = min(1, max(0, (v.y - 0.183) / 0.16))
                    let width = 0.271 + 0.12 * u * u * (3 - 2 * u)
                    widest = max(widest, abs(v.x - 0.5) - width)
                    nearest = max(nearest, abs(v.z))
                    bottom = max(bottom, v.y)
                    if j != 0 || t >= 1.45 { top = min(top, v.y) }
                }
            }
        }
        XCTAssertLessThan(widest, 0.004)
        XCTAssertLessThan(nearest, 0.32)
        XCTAssertLessThan(bottom, 0.887)
        XCTAssertGreaterThan(top, 0.07)
    }

    func testSeekingIsOrderIndependentInterpolatedAndClamped() {
        let a = PaperContents(seed: -9, count: 13, landing: 0, shakes: [3, 1.5], duration: 6)
        let b = PaperContents(seed: -9, count: 13, landing: 0, shakes: [1.5, 3], duration: 6)
        let c = PaperContents(seed: 9, count: 13, landing: 0, shakes: [1.5, 3], duration: 6)
        XCTAssertNotEqual(a.frame(at: 0), c.frame(at: 0))
        for t in [4.7, 0.2, 3.08, 0, 2.17, 6.0] { XCTAssertEqual(a.frame(at: t), b.frame(at: t)) }
        let middle = a.frame(at: 0.5 / 120)
        let left = a.frame(at: 0)
        let right = a.frame(at: 1.0 / 120)
        XCTAssertEqual(middle[0].y, (left[0].y + right[0].y) / 2, accuracy: 0.000001)
        XCTAssertNotEqual(middle[0].y, left[0].y)
        XCTAssertEqual(a.frame(at: -1), a.frame(at: 0))
        XCTAssertEqual(a.frame(at: 30), a.frame(at: 6))
    }
}
