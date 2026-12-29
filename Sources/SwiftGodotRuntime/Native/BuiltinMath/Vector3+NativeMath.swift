//
//  Vector3+NativeMath.swift
//  SwiftGodot
//
//  Swift ports of Godot's `Vector3` math, used by the custom builtin implementations.
//
//  Ported from Godot 4.7-stable:
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/vector3.h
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

extension Vector3 {
    /// `Vector3::RIGHT`.
    @inlinable
    static var nativeRight: Vector3 { Vector3(x: 1, y: 0, z: 0) }

    /// `Vector3::UP`.
    @inlinable
    static var nativeUp: Vector3 { Vector3(x: 0, y: 1, z: 0) }

    /// The component at `index`, as Godot's `operator[]`.
    @inlinable @inline(__always)
    func nativeComponent(_ index: Int) -> Float {
        switch index {
        case 0: return x
        case 1: return y
        default: return z
        }
    }

    /// `Vector3::dot`.
    @inlinable @inline(__always)
    func nativeDot(_ with: Vector3) -> Float {
        return x * with.x + y * with.y + z * with.z
    }

    /// `Vector3::cross`.
    @inlinable @inline(__always)
    func nativeCross(_ with: Vector3) -> Vector3 {
        return Vector3(
            x: (y * with.z) - (z * with.y),
            y: (z * with.x) - (x * with.z),
            z: (x * with.y) - (y * with.x)
        )
    }

    /// `Vector3::length_squared`.
    @inlinable @inline(__always)
    func nativeLengthSquared() -> Float {
        let x2 = x * x
        let y2 = y * y
        let z2 = z * z
        return x2 + y2 + z2
    }

    /// `Vector3::length`.
    @inlinable @inline(__always)
    func nativeLength() -> Float {
        let x2 = x * x
        let y2 = y * y
        let z2 = z * z
        return (x2 + y2 + z2).squareRoot()
    }

    /// `Vector3::operator*(real_t)`.
    @inlinable @inline(__always)
    func nativeScaled(_ scalar: Float) -> Vector3 {
        return Vector3(x: x * scalar, y: y * scalar, z: z * scalar)
    }

    /// `Vector3::is_finite`.
    @inlinable @inline(__always)
    func nativeIsFinite() -> Bool {
        return x.isFinite && y.isFinite && z.isFinite
    }

    /// `Vector3::is_zero_approx`.
    @inlinable @inline(__always)
    func nativeIsZeroApprox() -> Bool {
        return GodotMath.isZeroApprox(x) && GodotMath.isZeroApprox(y) && GodotMath.isZeroApprox(z)
    }

    /// `Vector3::is_normalized`.
    @inlinable @inline(__always)
    func nativeIsNormalized() -> Bool {
        // use length_squared() instead of length() to avoid sqrt(), makes it more stringent.
        return GodotMath.isEqualApprox(nativeLengthSquared(), 1, tolerance: GodotMath.unitEpsilon)
    }

    /// `Vector3::normalize`, which `Vector3::normalized` applies to a copy.
    @inlinable @inline(__always)
    mutating func nativeNormalize() {
        if !nativeIsFinite() {
            #if DEBUG
            reportBuiltinMathWarning("Vector3 cannot be normalized, the elements must be finite. Making (0, 0, 0) as a fallback.")
            #endif
            self = Vector3(x: 0, y: 0, z: 0)
            return
        }

        var l = nativeLengthSquared()
        if l == 0 {
            self = Vector3(x: 0, y: 0, z: 0)
        } else {
            l = l.squareRoot()
            x /= l
            y /= l
            z /= l
        }
    }

    /// `Vector3::normalized`.
    @inlinable @inline(__always)
    func nativeNormalized() -> Vector3 {
        var v = self
        v.nativeNormalize()
        return v
    }

    /// `Vector3::angle_to`.
    @inlinable @inline(__always)
    func nativeAngleTo(_ to: Vector3) -> Float {
        return _atan2(nativeCross(to).nativeLength(), nativeDot(to))
    }

    /// `Vector3::project`.
    @inlinable @inline(__always)
    func nativeProject(_ to: Vector3) -> Vector3 {
        return to.nativeScaled(nativeDot(to) / to.nativeLengthSquared())
    }

    /// `Vector3::get_any_perpendicular`.
    ///
    /// Not part of the extension API, but the shortest-arc `Quaternion` constructor uses it.
    @inlinable
    func nativeAnyPerpendicular() -> Vector3 {
        // Return the any perpendicular vector by cross product with the Vector3.RIGHT or Vector3.UP,
        // whichever has the greater angle to the current vector with the sign of each element positive.
        if nativeIsZeroApprox() {
            reportBuiltinMathError(condition: "is_zero_approx()", returning: "Vector3(0, 0, 0)", message: "The Vector3 must not be zero.")
            return Vector3(x: 0, y: 0, z: 0)
        }
        return nativeCross((Swift.abs(x) <= Swift.abs(y) && Swift.abs(x) <= Swift.abs(z)) ? Vector3.nativeRight : Vector3.nativeUp).nativeNormalized()
    }
}

#endif
