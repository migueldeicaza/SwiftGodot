//
//  BuiltinMathBenchmarks.swift
//  SwiftGodot
//
//  Times builtin math through the public API. Build with and without CUSTOM_BUILTIN_IMPLEMENTATIONS to compare the
//  Swift bodies with the engine calls. Prints "BENCH <name> <ns per call>".
//
//  It only reports timings and checks nothing, and takes several seconds in a debug build, so it runs only when asked
//  for by name:
//
//      SWIFTGODOT_TEST_FILTER="BuiltinMathBenchmarks" swift run SwiftGodotTestRunner
//
//  The runner builds debug, which doesn't inline across modules; numbers that reflect a shipping game need a release
//  build of the test extension.
//

import Foundation
import SwiftGodot

@SwiftGodotTestSuite
final class BuiltinMathBenchmarks {
    private struct SeededGenerator: Swift.RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private static let count = 1024
    private static let mask = count - 1
    private static let iterations = 1_000_000

    private var generator = SeededGenerator(state: 42)

    private func randomFloat(_ range: ClosedRange<Float>) -> Float {
        return Float.random(in: range, using: &generator)
    }

    private func randomVector() -> Vector3 {
        return Vector3(x: randomFloat(-10...10), y: randomFloat(-10...10), z: randomFloat(-10...10))
    }

    private func randomUnitVector() -> Vector3 {
        let v = randomVector()
        let length = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
        return Vector3(x: v.x / length, y: v.y / length, z: v.z / length)
    }

    private func randomUnitQuaternion() -> Quaternion {
        let q = Quaternion(x: randomFloat(-1...1), y: randomFloat(-1...1), z: randomFloat(-1...1), w: randomFloat(0.1...1))
        let length = (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w).squareRoot()
        return Quaternion(x: q.x / length, y: q.y / length, z: q.z / length, w: q.w / length)
    }

    /// Runs `body` for every iteration, several times, and prints the best time per call.
    ///
    /// - Parameters:
    ///   - name: the label printed with the result.
    ///   - body: one call of the operation under test; it returns a value folded into a sink so the call isn't removed.
    private func measure(_ name: String, _ body: (Int) -> Float) {
        var best = Duration.seconds(1_000)
        var sink: Float = 0
        let clock = ContinuousClock()
        for _ in 0..<5 {
            let elapsed = clock.measure {
                for i in 0..<Self.iterations {
                    sink += body(i & Self.mask)
                }
            }
            best = min(best, elapsed)
        }
        let nanoseconds = Double(best.components.seconds) * 1e9 + Double(best.components.attoseconds) / 1e9
        let perCall = (nanoseconds / Double(Self.iterations) * 100).rounded() / 100
        print("BENCH \(name)\t\(perCall)\t(sink \(sink.isFinite ? 0 : 1))")
    }

    /// Whether the run asked for this suite by name; otherwise the benchmark is skipped.
    private var isRequested: Bool {
        guard let filter = ProcessInfo.processInfo.environment["SWIFTGODOT_TEST_FILTER"] else {
            return false
        }
        return filter.split(separator: ".", maxSplits: 1).first.map(String.init) == Self.name
    }

    public func testBenchmarks() {
        guard isRequested else {
            print("BuiltinMathBenchmarks skipped: run it with SWIFTGODOT_TEST_FILTER=\(Self.name)")
            return
        }
        let vectors = (0..<Self.count).map { _ in randomVector() }
        let units = (0..<Self.count).map { _ in randomUnitVector() }
        let quaternions = (0..<Self.count).map { _ in randomUnitQuaternion() }
        let others = (0..<Self.count).map { _ in randomUnitQuaternion() }
        let bases = quaternions.map { q in Basis(from: q) }
        let scaledBases = bases.map { b in b * 1.5 }
        let transforms = (0..<Self.count).map { i in Transform3D(basis: scaledBases[i], origin: vectors[i]) }
        let angles = (0..<Self.count).map { _ in randomFloat(-3...3) }
        let weights = (0..<Self.count).map { _ in Double(randomFloat(0...1)) }

        // Already Swift before this change (PR #546); an engine call with the define off.
        measure("Vector3 + Vector3") { i in (vectors[i] + units[i]).x }

        measure("Vector3.length") { i in Float(vectors[i].length()) }
        measure("Vector3.normalized") { i in vectors[i].normalized().x }
        measure("Vector3.angleTo") { i in Float(vectors[i].angleTo(units[i])) }

        measure("Quaternion * Quaternion") { i in (quaternions[i] * others[i]).x }
        measure("Quaternion * Vector3") { i in (quaternions[i] * vectors[i]).x }
        measure("Quaternion.slerp") { i in quaternions[i].slerp(to: others[i], weight: weights[i]).x }
        measure("Quaternion.inverse") { i in quaternions[i].inverse().x }
        measure("Quaternion.getEuler") { i in quaternions[i].getEuler().x }
        measure("Quaternion(axis:angle:)") { i in Quaternion(axis: units[i], angle: angles[i]).x }
        measure("Quaternion(arcFrom:arcTo:)") { i in Quaternion(arcFrom: vectors[i], arcTo: units[i]).x }
        measure("Quaternion(from: Basis)") { i in Quaternion(from: bases[i]).x }

        measure("Basis * Basis") { i in (bases[i] * scaledBases[i]).x.x }
        measure("Basis * Vector3") { i in (bases[i] * vectors[i]).x }
        measure("Basis.inverse") { i in scaledBases[i].inverse().x.x }
        measure("Basis.orthonormalized") { i in scaledBases[i].orthonormalized().x.x }
        measure("Basis.getRotationQuaternion") { i in scaledBases[i].getRotationQuaternion().x }
        measure("Basis.getEuler") { i in bases[i].getEuler().x }
        measure("Basis(from: Quaternion)") { i in Basis(from: quaternions[i]).x.x }

        measure("Transform3D * Transform3D") { i in (transforms[i] * transforms[(i + 1) & Self.mask]).origin.x }
        measure("Transform3D * Vector3") { i in (transforms[i] * vectors[i]).x }
        measure("Transform3D.affineInverse") { i in transforms[i].affineInverse().origin.x }
    }
}
