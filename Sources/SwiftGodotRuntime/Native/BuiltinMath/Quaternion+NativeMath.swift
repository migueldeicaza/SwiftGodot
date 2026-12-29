//
//  Quaternion+NativeMath.swift
//  SwiftGodot
//
//  Swift ports of Godot's `Quaternion` math, used by the custom builtin implementations.
//
//  Ported from Godot 4.7-stable:
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/quaternion.h
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/quaternion.cpp
//

#if CUSTOM_BUILTIN_IMPLEMENTATIONS

#if canImport(Darwin)
import Darwin
#elseif os(Windows)
import ucrt
import WinSDK
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
#error("Unable to identify your C library.")
#endif

extension Quaternion {
    /// `Quaternion::dot`.
    @inlinable @inline(__always)
    func nativeDot(_ q: Quaternion) -> Float {
        return x * q.x + y * q.y + z * q.z + w * q.w
    }

    /// `Quaternion::length_squared`.
    @inlinable @inline(__always)
    func nativeLengthSquared() -> Float {
        return nativeDot(self)
    }

    /// `Quaternion::length`.
    @inlinable @inline(__always)
    func nativeLength() -> Float {
        return nativeLengthSquared().squareRoot()
    }

    /// `Quaternion::is_normalized`.
    @inlinable @inline(__always)
    func nativeIsNormalized() -> Bool {
        return GodotMath.isEqualApprox(nativeLengthSquared(), 1, tolerance: GodotMath.unitEpsilon) // use less epsilon
    }

    /// `Quaternion::is_finite`.
    @inlinable @inline(__always)
    func nativeIsFinite() -> Bool {
        return x.isFinite && y.isFinite && z.isFinite && w.isFinite
    }

    /// `Quaternion::operator-()`.
    @inlinable @inline(__always)
    func nativeNegated() -> Quaternion {
        return Quaternion(x: -x, y: -y, z: -z, w: -w)
    }

    /// `Quaternion::operator*(real_t)`.
    @inlinable @inline(__always)
    func nativeScaled(_ s: Float) -> Quaternion {
        return Quaternion(x: x * s, y: y * s, z: z * s, w: w * s)
    }

    /// `Quaternion::operator/(real_t)`.
    @inlinable @inline(__always)
    func nativeDivided(_ s: Float) -> Quaternion {
        return nativeScaled(1 / s)
    }

    /// `Quaternion::operator*(const Quaternion &)`.
    @inlinable @inline(__always)
    func nativeMultiplied(_ q: Quaternion) -> Quaternion {
        let xx = w * q.x + x * q.w + y * q.z - z * q.y
        let yy = w * q.y + y * q.w + z * q.x - x * q.z
        let zz = w * q.z + z * q.w + x * q.y - y * q.x
        let ww = w * q.w - x * q.x - y * q.y - z * q.z
        return Quaternion(x: xx, y: yy, z: zz, w: ww)
    }

    /// `Quaternion::xform`, which `Quaternion * Vector3` calls.
    @inlinable @inline(__always)
    func nativeXform(_ v: Vector3) -> Vector3 {
        #if DEBUG
        if !nativeIsNormalized() {
            reportBuiltinMathError(condition: "!is_normalized()", returning: "p_v", message: "The quaternion \(mathDescription) must be normalized.")
            return v
        }
        #endif
        let u = Vector3(x: x, y: y, z: z)
        let uv = u.nativeCross(v)
        return v + (uv.nativeScaled(w) + u.nativeCross(uv)).nativeScaled(2)
    }

    /// `Quaternion::normalize`.
    @inlinable @inline(__always)
    mutating func nativeNormalize() {
        #if DEBUG
        if !nativeIsFinite() {
            reportBuiltinMathWarning("Quaternion cannot be normalized, the elements should be finite.")
        }
        #endif
        self = nativeDivided(nativeLength())
    }

    /// `Quaternion::normalized`.
    @inlinable @inline(__always)
    func nativeNormalized() -> Quaternion {
        return nativeDivided(nativeLength())
    }

    /// `Quaternion::inverse`.
    @inlinable @inline(__always)
    func nativeInverse() -> Quaternion {
        #if DEBUG
        if !nativeIsNormalized() {
            reportBuiltinMathError(condition: "!is_normalized()", returning: "Quaternion()", message: "The quaternion \(mathDescription) must be normalized.")
            return Quaternion()
        }
        #endif
        return Quaternion(x: -x, y: -y, z: -z, w: w)
    }

    /// `Quaternion::angle_to`.
    @inlinable @inline(__always)
    func nativeAngleTo(_ to: Quaternion) -> Float {
        let d = nativeDot(to)
        // acos does clamping.
        return GodotMath.acos(d * d * 2 - 1)
    }

    /// `Quaternion::get_axis`.
    @inlinable @inline(__always)
    func nativeGetAxis() -> Vector3 {
        if Double(abs(w)) > 1 - GodotMath.cmpEpsilon {
            return Vector3(x: x, y: y, z: z)
        }
        let r: Float = 1 / (1 - w * w).squareRoot()
        return Vector3(x: x * r, y: y * r, z: z * r)
    }

    /// `Quaternion::get_angle`.
    @inlinable @inline(__always)
    func nativeGetAngle() -> Float {
        return 2 * GodotMath.acos(w)
    }

    /// `Quaternion::log`.
    @inlinable
    func nativeLog() -> Quaternion {
        let srcV = nativeGetAxis().nativeScaled(nativeGetAngle())
        return Quaternion(x: srcV.x, y: srcV.y, z: srcV.z, w: 0)
    }

    /// `Quaternion::exp`.
    @inlinable
    func nativeExp() -> Quaternion {
        var srcV = Vector3(x: x, y: y, z: z)
        let theta = srcV.nativeLength()
        srcV = srcV.nativeNormalized()
        if Double(theta) < GodotMath.cmpEpsilon || !srcV.nativeIsNormalized() {
            return Quaternion(x: 0, y: 0, z: 0, w: 1)
        }
        return Quaternion.nativeFromAxisAngle(srcV, theta)
    }

    /// `Quaternion::slerp`.
    @inlinable
    func nativeSlerp(to: Quaternion, weight: Float) -> Quaternion {
        #if DEBUG
        if !nativeIsNormalized() {
            reportBuiltinMathError(condition: "!is_normalized()", returning: "Quaternion()", message: "The start quaternion \(mathDescription) must be normalized.")
            return Quaternion()
        }
        if !to.nativeIsNormalized() {
            reportBuiltinMathError(condition: "!p_to.is_normalized()", returning: "Quaternion()", message: "The end quaternion \(to.mathDescription) must be normalized.")
            return Quaternion()
        }
        #endif
        let to1: Quaternion
        let omega: Float
        let sinom: Float
        let scale0: Float
        let scale1: Float

        // calc cosine
        var cosom = nativeDot(to)

        // adjust signs (if necessary)
        if cosom < 0 {
            cosom = -cosom
            to1 = to.nativeNegated()
        } else {
            to1 = to
        }

        // calculate coefficients

        if (1 - cosom) > GodotMath.cmpEpsilonReal {
            // standard case (slerp)
            omega = GodotMath.acos(cosom)
            sinom = _sin(omega)
            // Godot writes `1.0 - p_weight`: a double literal, so this sine is computed in double.
            scale0 = Float(sin((1.0 - Double(weight)) * Double(omega)) / Double(sinom))
            scale1 = _sin(weight * omega) / sinom
        } else {
            // "from" and "to" quaternions are very close
            //  ... so we can do a linear interpolation
            scale0 = 1 - weight
            scale1 = weight
        }
        // calculate final values
        return Quaternion(
            x: scale0 * x + scale1 * to1.x,
            y: scale0 * y + scale1 * to1.y,
            z: scale0 * z + scale1 * to1.z,
            w: scale0 * w + scale1 * to1.w
        )
    }

    /// `Quaternion::get_euler`.
    @inlinable
    func nativeGetEuler(order: Int64) -> Vector3 {
        #if DEBUG
        if !nativeIsNormalized() {
            reportBuiltinMathError(condition: "!is_normalized()", returning: "Vector3(0, 0, 0)", message: "The quaternion \(mathDescription) must be normalized.")
            return Vector3(x: 0, y: 0, z: 0)
        }
        #endif
        return Basis.nativeFromQuaternion(self).nativeGetEuler(order: order)
    }

    /// `Quaternion::from_euler`.
    ///
    /// Euler constructor expects a vector containing the Euler angles in the format
    /// (ax, ay, az), where ax is the angle of rotation around x axis,
    /// and similar for other axes.
    /// This implementation uses YXZ convention (Z is the first rotation).
    @inlinable
    static func nativeFromEuler(_ euler: Vector3) -> Quaternion {
        let halfA1 = euler.y * 0.5
        let halfA2 = euler.x * 0.5
        let halfA3 = euler.z * 0.5

        // R = Y(a1).X(a2).Z(a3) convention for Euler angles.
        // Conversion to quaternion as listed in https://ntrs.nasa.gov/archive/nasa/casi.ntrs.nasa.gov/19770024290.pdf (page A-6)
        // a3 is the angle of the first rotation, following the notation in this reference.

        let cosA1 = _cos(halfA1)
        let sinA1 = _sin(halfA1)
        let cosA2 = _cos(halfA2)
        let sinA2 = _sin(halfA2)
        let cosA3 = _cos(halfA3)
        let sinA3 = _sin(halfA3)

        return Quaternion(
            x: sinA1 * cosA2 * sinA3 + cosA1 * sinA2 * cosA3,
            y: sinA1 * cosA2 * cosA3 - cosA1 * sinA2 * sinA3,
            z: -sinA1 * sinA2 * cosA3 + cosA1 * cosA2 * sinA3,
            w: sinA1 * sinA2 * sinA3 + cosA1 * cosA2 * cosA3
        )
    }

    /// `Quaternion::Quaternion(const Vector3 &p_axis, real_t p_angle)`.
    @inlinable
    static func nativeFromAxisAngle(_ axis: Vector3, _ angle: Float) -> Quaternion {
        #if DEBUG
        if !axis.nativeIsNormalized() {
            reportBuiltinMathError(condition: "!p_axis.is_normalized()", message: "The axis Vector3 \(axis.mathDescription) must be normalized.")
            // Godot's constructor returns before setting any component, leaving the default value.
            return Quaternion()
        }
        #endif
        let d = axis.nativeLength()
        if d == 0 {
            return Quaternion(x: 0, y: 0, z: 0, w: 0)
        }
        let sinAngle = _sin(angle * 0.5)
        let cosAngle = _cos(angle * 0.5)
        let s = sinAngle / d
        return Quaternion(x: axis.x * s, y: axis.y * s, z: axis.z * s, w: cosAngle)
    }

    /// `Quaternion::Quaternion(const Vector3 &p_v0, const Vector3 &p_v1)`, the shortest arc.
    @inlinable
    static func nativeFromArc(_ v0: Vector3, _ v1: Vector3) -> Quaternion {
        var result = Quaternion()
        #if DEBUG
        if v0.nativeIsZeroApprox() || v1.nativeIsZeroApprox() {
            reportBuiltinMathError(condition: "p_v0.is_zero_approx() || p_v1.is_zero_approx()", message: "The vectors must not be zero.")
            // Godot's constructor returns before setting any component, leaving the default value.
            return result
        }
        #endif
        let almostOne: Float = 0.99999975
        let n0 = v0.nativeNormalized()
        let n1 = v1.nativeNormalized()
        let d = n0.nativeDot(n1)
        if abs(d) > almostOne {
            if d >= 0 {
                return result // Vectors are same.
            }
            let axis = n0.nativeAnyPerpendicular()
            result = Quaternion(x: axis.x, y: axis.y, z: axis.z, w: 0)
        } else {
            let c = n0.nativeCross(n1)
            let s = ((1 + d) * 2).squareRoot()
            let rs = 1 / s

            result = Quaternion(x: c.x * rs, y: c.y * rs, z: c.z * rs, w: s * 0.5)
        }
        result.nativeNormalize()
        return result
    }
}

#endif
