//
//  BuiltinMathParityTests.swift
//  SwiftGodot
//
//  Compares the Swift bodies that `CUSTOM_BUILTIN_IMPLEMENTATIONS` gives builtin math with the engine's results
//  for the same inputs.
//
//  The engine side runs through a GDScript, whose calls on Variants always go into the engine's C++ code
//  Results may differ in the last bits (Clang may fuse `a * b + c` into one instruction in
//  Godot's code, Swift doesn't), so values are compared with a small tolerance.
//
//  Bad input is included on purpose: in debug builds both sides report the same errors (Godot's `MATH_CHECKS`)
//  and must return the same fallback values, so this suite prints engine errors.
//

import SwiftGodot

@SwiftGodotTestSuite
final class BuiltinMathParityTests {
    // MARK: - Engine side

    private static let engineScriptSource = """
    extends RefCounted

    func v3_length(a): return a.length()
    func v3_distance_to(a, b): return a.distance_to(b)
    func v3_normalized(a): return a.normalized()
    func v3_angle_to(a, b): return a.angle_to(b)
    func v3_project(a, b): return a.project(b)

    func q_length(a): return a.length()
    func q_length_squared(a): return a.length_squared()
    func q_normalized(a): return a.normalized()
    func q_inverse(a): return a.inverse()
    func q_dot(a, b): return a.dot(b)
    func q_angle_to(a, b): return a.angle_to(b)
    func q_slerp(a, b, t): return a.slerp(b, t)
    func q_log(a): return a.log()
    func q_exp(a): return a.exp()
    func q_get_euler(a, order): return a.get_euler(order)
    func q_from_euler(e): return Quaternion.from_euler(e)
    func q_mul_q(a, b): return a * b
    func q_mul_v3(a, v): return a * v
    func q_mul_f(a, f): return a * f
    func q_from_axis_angle(axis, angle): return Quaternion(axis, angle)
    func q_from_arc(a, b): return Quaternion(a, b)
    func q_from_basis(b): return Quaternion(b)

    func b_determinant(a): return a.determinant()
    func b_transposed(a): return a.transposed()
    func b_inverse(a): return a.inverse()
    func b_orthonormalized(a): return a.orthonormalized()
    func b_get_rotation_quaternion(a): return a.get_rotation_quaternion()
    func b_get_euler(a, order): return a.get_euler(order)
    func b_mul_b(a, b): return a * b
    func b_mul_v3(a, v): return a * v
    func b_mul_f(a, f): return a * f
    func b_from_quaternion(q): return Basis(q)

    func t_affine_inverse(a): return a.affine_inverse()
    func t_mul_t(a, b): return a * b
    func t_mul_v3(a, v): return a * v
    """

    private var engineObject: RefCounted?

    /// An object whose script runs each operation in the engine.
    private func engine() -> RefCounted? {
        if let engineObject {
            return engineObject
        }
        let script = GDScript()
        script.sourceCode = Self.engineScriptSource
        let reloadResult = script.reload()
        guard reloadResult == .ok else {
            fail("GDScript.reload() failed with \(reloadResult)")
            return nil
        }
        let object = RefCounted()
        object.setScript(script.toVariant())
        engineObject = object
        return object
    }

    /// Releases the script object, so it doesn't outlive the test (suites have no tear-down).
    private func releaseEngine() {
        engineObject = nil
    }

    /// Calls `method` on the engine script.
    private func engineCall(_ method: String, _ arguments: Variant?...) -> Variant? {
        guard let object = engine() else {
            return nil
        }
        do {
            return try object.callScript(method: StringName(method), arguments: arguments)
        } catch {
            fail("Engine call \(method) failed: \(error)")
            return nil
        }
    }

    // MARK: - Comparison

    /// Whether two engine and Swift results agree, allowing for differences in the last bits.
    private func close(_ a: Float, _ b: Float) -> Bool {
        if a == b || (a.isNaN && b.isNaN) {
            return true
        }
        let tolerance: Float = 0.00001 * Swift.max(1, Swift.abs(a), Swift.abs(b))
        return Swift.abs(a - b) <= tolerance
    }

    private func close(_ a: Vector3, _ b: Vector3) -> Bool {
        return close(a.x, b.x) && close(a.y, b.y) && close(a.z, b.z)
    }

    private func close(_ a: Quaternion, _ b: Quaternion) -> Bool {
        return close(a.x, b.x) && close(a.y, b.y) && close(a.z, b.z) && close(a.w, b.w)
    }

    private func close(_ a: Basis, _ b: Basis) -> Bool {
        return close(a.x, b.x) && close(a.y, b.y) && close(a.z, b.z)
    }

    private func close(_ a: Transform3D, _ b: Transform3D) -> Bool {
        return close(a.basis, b.basis) && close(a.origin, b.origin)
    }

    private func check(_ name: String, swift: Double, engine: Variant?, file: StaticString = #file, line: UInt = #line) {
        guard let engine, let engineValue = Double(engine) else {
            fail("\(name): the engine returned \(String(describing: engine)), not a float", file: file, line: line)
            return
        }
        // Both sides compute in real_t (Float) and widen the result.
        assertTrue(close(Float(swift), Float(engineValue)), "\(name): Swift \(swift), engine \(engineValue)", file: file, line: line)
    }

    private func check(_ name: String, swift: Vector3, engine: Variant?, file: StaticString = #file, line: UInt = #line) {
        guard let engine, let engineValue = Vector3(engine) else {
            fail("\(name): the engine returned \(String(describing: engine)), not a Vector3", file: file, line: line)
            return
        }
        assertTrue(close(swift, engineValue), "\(name): Swift \(swift), engine \(engineValue)", file: file, line: line)
    }

    private func check(_ name: String, swift: Quaternion, engine: Variant?, file: StaticString = #file, line: UInt = #line) {
        guard let engine, let engineValue = Quaternion(engine) else {
            fail("\(name): the engine returned \(String(describing: engine)), not a Quaternion", file: file, line: line)
            return
        }
        assertTrue(close(swift, engineValue), "\(name): Swift \(swift), engine \(engineValue)", file: file, line: line)
    }

    private func check(_ name: String, swift: Basis, engine: Variant?, file: StaticString = #file, line: UInt = #line) {
        guard let engine, let engineValue = Basis(engine) else {
            fail("\(name): the engine returned \(String(describing: engine)), not a Basis", file: file, line: line)
            return
        }
        assertTrue(close(swift, engineValue), "\(name): Swift \(swift), engine \(engineValue)", file: file, line: line)
    }

    private func check(_ name: String, swift: Transform3D, engine: Variant?, file: StaticString = #file, line: UInt = #line) {
        guard let engine, let engineValue = Transform3D(engine) else {
            fail("\(name): the engine returned \(String(describing: engine)), not a Transform3D", file: file, line: line)
            return
        }
        assertTrue(close(swift, engineValue), "\(name): Swift \(swift), engine \(engineValue)", file: file, line: line)
    }

    // MARK: - Inputs

    /// A small deterministic generator (SplitMix64), so failures reproduce.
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

    private var generator = SeededGenerator(state: 0x5EED_0F_607D07)

    private let randomCount = 200

    private func randomFloat(_ range: ClosedRange<Float> = -10...10) -> Float {
        return Float.random(in: range, using: &generator)
    }

    private func randomVector(_ range: ClosedRange<Float> = -10...10) -> Vector3 {
        return Vector3(x: randomFloat(range), y: randomFloat(range), z: randomFloat(range))
    }

    /// A random unit quaternion, built component by component so that it doesn't depend on the code under test.
    private func randomUnitQuaternion() -> Quaternion {
        while true {
            let q = Quaternion(x: randomFloat(-1...1), y: randomFloat(-1...1), z: randomFloat(-1...1), w: randomFloat(-1...1))
            let lengthSquared = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w
            if lengthSquared > 0.01 && lengthSquared <= 1 {
                let length = lengthSquared.squareRoot()
                return Quaternion(x: q.x / length, y: q.y / length, z: q.z / length, w: q.w / length)
            }
        }
    }

    /// A random basis with any rotation, scale and shear.
    private func randomBasis() -> Basis {
        return Basis(xAxis: randomVector(-2...2), yAxis: randomVector(-2...2), zAxis: randomVector(-2...2))
    }

    /// A random rotation with positive or negative scale, the kind of basis `getRotationQuaternion` expects.
    private func randomRotationScaleBasis() -> Basis {
        let rotation = Basis(from: randomUnitQuaternion())
        let scale = randomVector(0.1...3)
        let sign: Float = Bool.random(using: &generator) ? 1 : -1
        return Basis(
            xAxis: rotation.x * Double(scale.x * sign),
            yAxis: rotation.y * Double(scale.y * sign),
            zAxis: rotation.z * Double(scale.z * sign)
        )
    }

    private func randomTransform() -> Transform3D {
        return Transform3D(basis: randomBasis(), origin: randomVector())
    }

    private let axisVectors: [Vector3] = [
        Vector3(x: 1, y: 0, z: 0), Vector3(x: 0, y: 1, z: 0), Vector3(x: 0, y: 0, z: 1),
        Vector3(x: -1, y: 0, z: 0), Vector3(x: 0, y: -1, z: 0), Vector3(x: 0, y: 0, z: -1),
    ]

    /// Rotations that hit special branches: identity, half turns, quarter turns and pure single-axis rotations.
    private var specialQuaternions: [Quaternion] {
        var result = [Quaternion(), Quaternion(x: 1, y: 0, z: 0, w: 0), Quaternion(x: 0, y: 1, z: 0, w: 0), Quaternion(x: 0, y: 0, z: 1, w: 0)]
        let s = Float(0.5).squareRoot()
        result += [
            Quaternion(x: s, y: 0, z: 0, w: s), Quaternion(x: 0, y: s, z: 0, w: s), Quaternion(x: 0, y: 0, z: s, w: s),
            Quaternion(x: -s, y: 0, z: 0, w: s), Quaternion(x: 0, y: -s, z: 0, w: s), Quaternion(x: 0, y: 0, z: -s, w: s),
            Quaternion(x: 0.258819, y: 0, z: 0, w: 0.9659258), Quaternion(x: 0, y: 0.258819, z: 0, w: 0.9659258),
            Quaternion(x: 0, y: 0, z: -0.258819, w: 0.9659258),
        ]
        return result
    }

    // MARK: - Vector3

    /// Whether the engine and Swift agree on how to normalize `vector`.
    ///
    /// Swift follows Godot 4.7, which returns a zero vector for input that is not finite. Older engines return NaN.
    private func engineNormalizes(_ vector: Vector3) -> Bool {
        godotVersion >= .v4_7 || vector.isFinite()
    }

    public func testVector3() {
        defer { releaseEngine() }
        var vectors = axisVectors + [Vector3(), Vector3(x: 3, y: 4, z: 0), Vector3(x: 1e-20, y: 0, z: 0), Vector3(x: .infinity, y: 0, z: 0), Vector3(x: .nan, y: 1, z: 2)]
        for _ in 0..<randomCount {
            vectors.append(randomVector())
        }
        for (index, a) in vectors.enumerated() {
            let b = index % 3 == 0 ? a * 2.0 : (index % 3 == 1 ? -a : randomVector())
            check("Vector3.length \(a)", swift: a.length(), engine: engineCall("v3_length", Variant(a)))
            check("Vector3.distanceTo \(a) \(b)", swift: a.distanceTo(b), engine: engineCall("v3_distance_to", Variant(a), Variant(b)))
            if engineNormalizes(a) {
                check("Vector3.normalized \(a)", swift: a.normalized(), engine: engineCall("v3_normalized", Variant(a)))
            }
            check("Vector3.angleTo \(a) \(b)", swift: a.angleTo(b), engine: engineCall("v3_angle_to", Variant(a), Variant(b)))
            if b.lengthSquared() > 0 {
                check("Vector3.project \(a) \(b)", swift: a.project(b: b), engine: engineCall("v3_project", Variant(a), Variant(b)))
            }
        }
    }

    // MARK: - Quaternion

    public func testQuaternionMethods() {
        defer { releaseEngine() }
        var quaternions = specialQuaternions
        for _ in 0..<randomCount {
            quaternions.append(randomUnitQuaternion())
        }
        for (index, a) in quaternions.enumerated() {
            let b = index % 4 == 0 ? a : (index % 4 == 1 ? Quaternion(x: -a.x, y: -a.y, z: -a.z, w: -a.w) : randomUnitQuaternion())
            let t = Double(randomFloat(-0.5...1.5))
            check("Quaternion.length \(a)", swift: a.length(), engine: engineCall("q_length", Variant(a)))
            check("Quaternion.lengthSquared \(a)", swift: a.lengthSquared(), engine: engineCall("q_length_squared", Variant(a)))
            check("Quaternion.normalized \(a)", swift: a.normalized(), engine: engineCall("q_normalized", Variant(a)))
            check("Quaternion.inverse \(a)", swift: a.inverse(), engine: engineCall("q_inverse", Variant(a)))
            check("Quaternion.dot \(a) \(b)", swift: a.dot(with: b), engine: engineCall("q_dot", Variant(a), Variant(b)))
            check("Quaternion.angleTo \(a) \(b)", swift: a.angleTo(b), engine: engineCall("q_angle_to", Variant(a), Variant(b)))
            check("Quaternion.slerp \(a) \(b) \(t)", swift: a.slerp(to: b, weight: t), engine: engineCall("q_slerp", Variant(a), Variant(b), Variant(t)))
            check("Quaternion.log \(a)", swift: a.log(), engine: engineCall("q_log", Variant(a)))
            check("Quaternion.exp \(a.log())", swift: a.log().exp(), engine: engineCall("q_exp", Variant(a.log())))
            for order in Int64(0)...5 {
                check("Quaternion.getEuler \(a) order \(order)", swift: a.getEuler(order: order), engine: engineCall("q_get_euler", Variant(a), Variant(order)))
            }
        }
    }

    public func testQuaternionSlerpNearlyEqual() {
        defer { releaseEngine() }
        // The linear-blend branch of slerp, and the edge of it.
        for _ in 0..<randomCount {
            let a = randomUnitQuaternion()
            let delta = randomFloat(0.0000001...0.01)
            var b = Quaternion(x: a.x + delta, y: a.y - delta, z: a.z, w: a.w)
            let length = (b.x * b.x + b.y * b.y + b.z * b.z + b.w * b.w).squareRoot()
            b = Quaternion(x: b.x / length, y: b.y / length, z: b.z / length, w: b.w / length)
            let t = Double(randomFloat(0...1))
            check("Quaternion.slerp \(a) \(b) \(t)", swift: a.slerp(to: b, weight: t), engine: engineCall("q_slerp", Variant(a), Variant(b), Variant(t)))
        }
    }

    public func testQuaternionFromEuler() {
        defer { releaseEngine() }
        var eulers: [Vector3] = [Vector3(), Vector3(x: Float(Double.pi / 2), y: 0, z: 0), Vector3(x: 0, y: Float(Double.pi), z: 0)]
        for _ in 0..<randomCount {
            eulers.append(randomVector(-7...7))
        }
        for euler in eulers {
            check("Quaternion.fromEuler \(euler)", swift: Quaternion.fromEuler(euler), engine: engineCall("q_from_euler", Variant(euler)))
        }
    }

    public func testQuaternionOperators() {
        defer { releaseEngine() }
        var quaternions = specialQuaternions
        for _ in 0..<randomCount {
            quaternions.append(randomUnitQuaternion())
        }
        for a in quaternions {
            let b = randomUnitQuaternion()
            let v = randomVector()
            let f = Double(randomFloat())
            check("Quaternion * Quaternion \(a) \(b)", swift: a * b, engine: engineCall("q_mul_q", Variant(a), Variant(b)))
            check("Quaternion * Vector3 \(a) \(v)", swift: a * v, engine: engineCall("q_mul_v3", Variant(a), Variant(v)))
            check("Quaternion * Double \(a) \(f)", swift: a * f, engine: engineCall("q_mul_f", Variant(a), Variant(f)))
        }
    }

    public func testQuaternionConstructors() {
        defer { releaseEngine() }
        // Axis and angle.
        var axes = axisVectors + [Vector3()]
        for _ in 0..<randomCount {
            axes.append(randomVector().normalized())
        }
        for axis in axes {
            let angle = randomFloat(-7...7)
            check("Quaternion(axis: \(axis), angle: \(angle))", swift: Quaternion(axis: axis, angle: angle), engine: engineCall("q_from_axis_angle", Variant(axis), Variant(Double(angle))))
        }

        // Shortest arc: random, parallel, opposite and nearly opposite vectors.
        var arcs: [(Vector3, Vector3)] = []
        for a in axisVectors {
            for b in axisVectors {
                arcs.append((a, b))
            }
        }
        for _ in 0..<randomCount {
            let a = randomVector()
            arcs.append((a, randomVector()))
            arcs.append((a, a * 3.0))
            arcs.append((a, -a))
            arcs.append((a, -a + randomVector(-0.0001...0.0001)))
        }
        for (a, b) in arcs {
            check("Quaternion(arcFrom: \(a), arcTo: \(b))", swift: Quaternion(arcFrom: a, arcTo: b), engine: engineCall("q_from_arc", Variant(a), Variant(b)))
        }

        // From a rotation basis.
        var bases = specialQuaternions.map { Basis(from: $0) }
        for _ in 0..<randomCount {
            bases.append(Basis(from: randomUnitQuaternion()))
        }
        for basis in bases {
            check("Quaternion(from: \(basis))", swift: Quaternion(from: basis), engine: engineCall("q_from_basis", Variant(basis)))
        }
    }

    // MARK: - Basis

    public func testBasisMethods() {
        defer { releaseEngine() }
        var bases = specialQuaternions.map { Basis(from: $0) }
        bases.append(Basis(xAxis: Vector3(x: 2, y: 0, z: 0), yAxis: Vector3(x: 0, y: -3, z: 0), zAxis: Vector3(x: 0, y: 0, z: 0.5)))
        for _ in 0..<randomCount {
            bases.append(randomBasis())
            bases.append(randomRotationScaleBasis())
        }
        for (index, a) in bases.enumerated() {
            let b = bases[(index * 7 + 3) % bases.count]
            let v = randomVector()
            let f = Double(randomFloat())
            check("Basis.determinant \(a)", swift: a.determinant(), engine: engineCall("b_determinant", Variant(a)))
            check("Basis.transposed \(a)", swift: a.transposed(), engine: engineCall("b_transposed", Variant(a)))
            check("Basis.inverse \(a)", swift: a.inverse(), engine: engineCall("b_inverse", Variant(a)))
            check("Basis.orthonormalized \(a)", swift: a.orthonormalized(), engine: engineCall("b_orthonormalized", Variant(a)))
            check("Basis * Basis \(a) \(b)", swift: a * b, engine: engineCall("b_mul_b", Variant(a), Variant(b)))
            check("Basis * Vector3 \(a) \(v)", swift: a * v, engine: engineCall("b_mul_v3", Variant(a), Variant(v)))
            check("Basis * Double \(a) \(f)", swift: a * f, engine: engineCall("b_mul_f", Variant(a), Variant(f)))
        }
    }

    public func testBasisRotation() {
        defer { releaseEngine() }
        var bases = specialQuaternions.map { Basis(from: $0) }
        for _ in 0..<randomCount {
            bases.append(randomRotationScaleBasis())
        }
        for a in bases {
            check("Basis.getRotationQuaternion \(a)", swift: a.getRotationQuaternion(), engine: engineCall("b_get_rotation_quaternion", Variant(a)))
        }

        // get_euler expects a rotation; pure rotations hit the special branches.
        var rotations = specialQuaternions.map { Basis(from: $0) }
        for _ in 0..<randomCount {
            rotations.append(Basis(from: randomUnitQuaternion()))
        }
        for a in rotations {
            for order in Int64(0)...5 {
                check("Basis.getEuler \(a) order \(order)", swift: a.getEuler(order: order), engine: engineCall("b_get_euler", Variant(a), Variant(order)))
            }
        }
    }

    public func testBasisFromQuaternion() {
        defer { releaseEngine() }
        var quaternions = specialQuaternions
        for _ in 0..<randomCount {
            quaternions.append(randomUnitQuaternion())
            // Not normalized: set_quaternion divides by the length squared.
            let q = randomUnitQuaternion()
            quaternions.append(Quaternion(x: q.x * 2, y: q.y * 2, z: q.z * 2, w: q.w * 2))
        }
        for q in quaternions {
            check("Basis(from: \(q))", swift: Basis(from: q), engine: engineCall("b_from_quaternion", Variant(q)))
        }
    }

    // MARK: - Transform3D

    public func testTransform3D() {
        defer { releaseEngine() }
        var transforms = [Transform3D()]
        for _ in 0..<randomCount {
            transforms.append(randomTransform())
            transforms.append(Transform3D(basis: randomRotationScaleBasis(), origin: randomVector()))
        }
        for (index, a) in transforms.enumerated() {
            let b = transforms[(index * 5 + 1) % transforms.count]
            let v = randomVector()
            check("Transform3D.affineInverse \(a)", swift: a.affineInverse(), engine: engineCall("t_affine_inverse", Variant(a)))
            check("Transform3D * Transform3D \(a) \(b)", swift: a * b, engine: engineCall("t_mul_t", Variant(a), Variant(b)))
            check("Transform3D * Vector3 \(a) \(v)", swift: a * v, engine: engineCall("t_mul_v3", Variant(a), Variant(v)))
        }
    }

    // MARK: - Bad input

    /// Godot rejects these inputs. In debug builds both sides print the same errors and return the same fallback values.
    /// In release builds both compute through (and may return NaN or infinity).
    public func testBadInput() {
        defer { releaseEngine() }
        let unnormalized = Quaternion(x: 1, y: 2, z: 3, w: 4)
        let zeroQuaternion = Quaternion(x: 0, y: 0, z: 0, w: 0)
        let unit = Quaternion(x: 0, y: 0, z: 0, w: 1)
        let v = Vector3(x: 1, y: 2, z: 3)

        check("unnormalized Quaternion.inverse", swift: unnormalized.inverse(), engine: engineCall("q_inverse", Variant(unnormalized)))
        check("unnormalized Quaternion.slerp from", swift: unnormalized.slerp(to: unit, weight: 0.5), engine: engineCall("q_slerp", Variant(unnormalized), Variant(unit), Variant(0.5)))
        check("unnormalized Quaternion.slerp to", swift: unit.slerp(to: unnormalized, weight: 0.5), engine: engineCall("q_slerp", Variant(unit), Variant(unnormalized), Variant(0.5)))
        check("unnormalized Quaternion * Vector3", swift: unnormalized * v, engine: engineCall("q_mul_v3", Variant(unnormalized), Variant(v)))
        check("unnormalized Quaternion.getEuler", swift: unnormalized.getEuler(), engine: engineCall("q_get_euler", Variant(unnormalized), Variant(Int64(2))))
        check("zero Quaternion.normalized", swift: zeroQuaternion.normalized(), engine: engineCall("q_normalized", Variant(zeroQuaternion)))
        check("zero Quaternion.log", swift: zeroQuaternion.log(), engine: engineCall("q_log", Variant(zeroQuaternion)))

        check("Quaternion(axis:angle:) unnormalized axis", swift: Quaternion(axis: v, angle: 1), engine: engineCall("q_from_axis_angle", Variant(v), Variant(1.0)))
        check("Quaternion(arcFrom:arcTo:) zero vector", swift: Quaternion(arcFrom: Vector3(), arcTo: v), engine: engineCall("q_from_arc", Variant(Vector3()), Variant(v)))

        let singular = Basis(xAxis: Vector3(x: 1, y: 2, z: 3), yAxis: Vector3(x: 2, y: 4, z: 6), zAxis: Vector3(x: 0, y: 1, z: 0))
        let scaled = Basis(xAxis: Vector3(x: 2, y: 0, z: 0), yAxis: Vector3(x: 0, y: 2, z: 0), zAxis: Vector3(x: 0, y: 0, z: 2))
        check("singular Basis.inverse", swift: singular.inverse(), engine: engineCall("b_inverse", Variant(singular)))
        check("singular Transform3D.affineInverse", swift: Transform3D(basis: singular, origin: v).affineInverse(), engine: engineCall("t_affine_inverse", Variant(Transform3D(basis: singular, origin: v))))
        check("scaled Quaternion(from: Basis)", swift: Quaternion(from: scaled), engine: engineCall("q_from_basis", Variant(scaled)))
        check("Basis.getEuler invalid order", swift: Basis().getEuler(order: 7), engine: engineCall("b_get_euler", Variant(Basis()), Variant(Int64(7))))
        let infinite = Vector3(x: .infinity, y: 0, z: 0)
        if engineNormalizes(infinite) {
            check("Vector3.normalized infinite", swift: infinite.normalized(), engine: engineCall("v3_normalized", Variant(infinite)))
        }
    }
}
