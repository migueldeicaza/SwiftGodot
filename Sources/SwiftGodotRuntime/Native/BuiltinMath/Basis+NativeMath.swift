//
//  Basis+NativeMath.swift
//  SwiftGodot
//
//  Swift ports of Godot's `Basis` math, used by the custom builtin implementations.
//
//  Godot stores a basis as three rows (`rows[3]`), and so does SwiftGodot: `Basis.x`, `y` and `z` are Godot's
//  `rows[0]`, `rows[1]` and `rows[2]`, not the basis's axes (its columns). The ports name elements `mRC`
//  for `rows[R][C]`, so they read like Godot's code.
//
//  Ported from Godot 4.7-stable:
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/basis.h
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/basis.cpp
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

extension Basis {
    /// `Basis::set(xx, xy, xz, yx, yy, yz, zx, zy, zz)`: a basis from its elements, row by row.
    @inlinable @inline(__always)
    static func nativeRows(
        _ xx: Float, _ xy: Float, _ xz: Float,
        _ yx: Float, _ yy: Float, _ yz: Float,
        _ zx: Float, _ zy: Float, _ zz: Float
    ) -> Basis {
        var b = Basis()
        b.x = Vector3(x: xx, y: xy, z: xz)
        b.y = Vector3(x: yx, y: yy, z: yz)
        b.z = Vector3(x: zx, y: zy, z: zz)
        return b
    }

    /// `rows[p_row]`.
    @inlinable @inline(__always)
    func nativeRow(_ row: Int) -> Vector3 {
        switch row {
        case 0: return x
        case 1: return y
        default: return z
        }
    }

    /// `rows[p_row][p_column]`.
    @inlinable @inline(__always)
    func nativeElement(_ row: Int, _ column: Int) -> Float {
        return nativeRow(row).nativeComponent(column)
    }

    /// `Basis::get_column`.
    @inlinable @inline(__always)
    func nativeColumn(_ index: Int) -> Vector3 {
        // Get actual basis axis column (we store transposed as rows for performance).
        return Vector3(x: x.nativeComponent(index), y: y.nativeComponent(index), z: z.nativeComponent(index))
    }

    /// `Basis::set_column` for all three columns.
    @inlinable @inline(__always)
    static func nativeColumns(_ c0: Vector3, _ c1: Vector3, _ c2: Vector3) -> Basis {
        return nativeRows(
            c0.x, c1.x, c2.x,
            c0.y, c1.y, c2.y,
            c0.z, c1.z, c2.z
        )
    }

    /// `Basis::tdotx`.
    @inlinable @inline(__always)
    func nativeTdotx(_ v: Vector3) -> Float {
        return x.x * v.x + y.x * v.y + z.x * v.z
    }

    /// `Basis::tdoty`.
    @inlinable @inline(__always)
    func nativeTdoty(_ v: Vector3) -> Float {
        return x.y * v.x + y.y * v.y + z.y * v.z
    }

    /// `Basis::tdotz`.
    @inlinable @inline(__always)
    func nativeTdotz(_ v: Vector3) -> Float {
        return x.z * v.x + y.z * v.y + z.z * v.z
    }

    /// `Basis::determinant`.
    @inlinable @inline(__always)
    func nativeDeterminant() -> Float {
        let m00 = x.x, m01 = x.y, m02 = x.z
        let m10 = y.x, m11 = y.y, m12 = y.z
        let m20 = z.x, m21 = z.y, m22 = z.z
        return m00 * (m11 * m22 - m21 * m12) -
            m10 * (m01 * m22 - m21 * m02) +
            m20 * (m01 * m12 - m11 * m02)
    }

    /// `Basis::xform`, which `Basis * Vector3` calls.
    @inlinable @inline(__always)
    func nativeXform(_ v: Vector3) -> Vector3 {
        return Vector3(x: x.nativeDot(v), y: y.nativeDot(v), z: z.nativeDot(v))
    }

    /// `Basis::operator*(const Basis &)`.
    @inlinable @inline(__always)
    func nativeMultiplied(_ m: Basis) -> Basis {
        return Basis.nativeRows(
            m.nativeTdotx(x), m.nativeTdoty(x), m.nativeTdotz(x),
            m.nativeTdotx(y), m.nativeTdoty(y), m.nativeTdotz(y),
            m.nativeTdotx(z), m.nativeTdoty(z), m.nativeTdotz(z)
        )
    }

    /// `Basis::operator*(real_t)`.
    @inlinable @inline(__always)
    func nativeScaled(_ value: Float) -> Basis {
        var b = self
        b.x = x.nativeScaled(value)
        b.y = y.nativeScaled(value)
        b.z = z.nativeScaled(value)
        return b
    }

    /// `Basis::scale`: multiplies the matrix from the left by the scaling matrix.
    @inlinable @inline(__always)
    mutating func nativeScale(_ scale: Vector3) {
        x = x.nativeScaled(scale.x)
        y = y.nativeScaled(scale.y)
        z = z.nativeScaled(scale.z)
    }

    /// `Basis::transposed`.
    @inlinable @inline(__always)
    func nativeTransposed() -> Basis {
        return Basis.nativeRows(
            x.x, y.x, z.x,
            x.y, y.y, z.y,
            x.z, y.z, z.z
        )
    }

    /// `Basis::invert`, which `Basis::inverse` applies to a copy.
    @inlinable @inline(__always)
    mutating func nativeInvert() {
        let m00 = x.x, m01 = x.y, m02 = x.z
        let m10 = y.x, m11 = y.y, m12 = y.z
        let m20 = z.x, m21 = z.y, m22 = z.z

        // cofac(row1, col1, row2, col2) = rows[row1][col1] * rows[row2][col2] - rows[row1][col2] * rows[row2][col1]
        let co0 = m11 * m22 - m12 * m21 // cofac(1, 1, 2, 2)
        let co1 = m12 * m20 - m10 * m22 // cofac(1, 2, 2, 0)
        let co2 = m10 * m21 - m11 * m20 // cofac(1, 0, 2, 1)
        let det = m00 * co0 +
            m01 * co1 +
            m02 * co2
        #if DEBUG
        if det == 0 {
            reportBuiltinMathError(condition: "det == 0")
            return
        }
        #endif
        let s: Float = 1 / det

        self = Basis.nativeRows(
            co0 * s, (m02 * m21 - m01 * m22) * s, (m01 * m12 - m02 * m11) * s, // cofac(0, 2, 2, 1), cofac(0, 1, 1, 2)
            co1 * s, (m00 * m22 - m02 * m20) * s, (m02 * m10 - m00 * m12) * s, // cofac(0, 0, 2, 2), cofac(0, 2, 1, 0)
            co2 * s, (m01 * m20 - m00 * m21) * s, (m00 * m11 - m01 * m10) * s  // cofac(0, 1, 2, 0), cofac(0, 0, 1, 1)
        )
    }

    /// `Basis::inverse`.
    @inlinable @inline(__always)
    func nativeInverse() -> Basis {
        var inv = self
        inv.nativeInvert()
        return inv
    }

    /// `Basis::orthonormalize`, which `Basis::orthonormalized` applies to a copy.
    @inlinable @inline(__always)
    mutating func nativeOrthonormalize() {
        // Gram-Schmidt Process:

        var x = nativeColumn(0)
        var y = nativeColumn(1)
        var z = nativeColumn(2)

        x.nativeNormalize()
        y = (y - x.nativeScaled(x.nativeDot(y)))
        y.nativeNormalize()
        z = (z - x.nativeScaled(x.nativeDot(z)) - y.nativeScaled(y.nativeDot(z)))
        z.nativeNormalize()

        self = Basis.nativeColumns(x, y, z)
    }

    /// `Basis::orthonormalized`.
    @inlinable @inline(__always)
    func nativeOrthonormalized() -> Basis {
        var c = self
        c.nativeOrthonormalize()
        return c
    }

    /// `Basis::is_conformal`.
    @inlinable
    func nativeIsConformal() -> Bool {
        let x = nativeColumn(0)
        let y = nativeColumn(1)
        let z = nativeColumn(2)
        let xLenSq = x.nativeLengthSquared()
        return GodotMath.isEqualApprox(xLenSq, y.nativeLengthSquared()) &&
            GodotMath.isEqualApprox(xLenSq, z.nativeLengthSquared()) &&
            GodotMath.isZeroApprox(x.nativeDot(y)) &&
            GodotMath.isZeroApprox(x.nativeDot(z)) &&
            GodotMath.isZeroApprox(y.nativeDot(z))
    }

    /// `Basis::is_rotation`.
    @inlinable
    func nativeIsRotation() -> Bool {
        return nativeIsConformal() && GodotMath.isEqualApprox(nativeDeterminant(), 1, tolerance: GodotMath.unitEpsilon)
    }

    /// `Basis::get_quaternion`, which `Quaternion(from: Basis)` calls.
    @inlinable
    func nativeGetQuaternion() -> Quaternion {
        #if DEBUG
        if !nativeIsRotation() {
            reportBuiltinMathError(condition: "!is_rotation()", returning: "Quaternion()", message: "Basis \(mathDescription) must be normalized in order to be casted to a Quaternion. Use get_rotation_quaternion() or call orthonormalized() if the Basis contains linearly independent vectors.")
            return Quaternion()
        }
        #endif
        /* Allow getting a quaternion from an unnormalized transform */
        let m = self
        let trace = m.x.x + m.y.y + m.z.z
        var temp: (Float, Float, Float, Float) = (0, 0, 0, 0)

        if trace > 0 {
            var s = (trace + 1).squareRoot()
            temp.3 = (s * 0.5)
            s = 0.5 / s

            temp.0 = ((m.z.y - m.y.z) * s)
            temp.1 = ((m.x.z - m.z.x) * s)
            temp.2 = ((m.y.x - m.x.y) * s)
        } else {
            let i = m.x.x < m.y.y
                ? (m.y.y < m.z.z ? 2 : 1)
                : (m.x.x < m.z.z ? 2 : 0)
            let j = (i + 1) % 3
            let k = (i + 2) % 3

            // temp[index] = value, for index 0...2.
            func setTemp(_ index: Int, _ value: Float) {
                switch index {
                case 0: temp.0 = value
                case 1: temp.1 = value
                default: temp.2 = value
                }
            }

            var s = (m.nativeElement(i, i) - m.nativeElement(j, j) - m.nativeElement(k, k) + 1).squareRoot()
            setTemp(i, s * 0.5)
            s = 0.5 / s

            temp.3 = (m.nativeElement(k, j) - m.nativeElement(j, k)) * s
            setTemp(j, (m.nativeElement(j, i) + m.nativeElement(i, j)) * s)
            setTemp(k, (m.nativeElement(k, i) + m.nativeElement(i, k)) * s)
        }

        return Quaternion(x: temp.0, y: temp.1, z: temp.2, w: temp.3)
    }

    /// `Basis::get_rotation_quaternion`.
    @inlinable
    func nativeGetRotationQuaternion() -> Quaternion {
        // Assumes that the matrix can be decomposed into a proper rotation and scaling matrix as M = R.S,
        // and returns the Euler angles corresponding to the rotation part, complementing get_scale().
        // See the comment in get_scale() for further information.
        var m = nativeOrthonormalized()
        let det = m.nativeDeterminant()
        if det < 0 {
            // Ensure that the determinant is 1, such that result is a proper rotation matrix which can be represented by Euler angles.
            m.nativeScale(Vector3(x: -1, y: -1, z: -1))
        }

        return m.nativeGetQuaternion()
    }

    /// `Basis::set_quaternion`, which `Basis(from: Quaternion)` calls.
    @inlinable
    static func nativeFromQuaternion(_ quaternion: Quaternion) -> Basis {
        let d = quaternion.nativeLengthSquared()
        let s: Float = 2 / d
        let xs = quaternion.x * s, ys = quaternion.y * s, zs = quaternion.z * s
        let wx = quaternion.w * xs, wy = quaternion.w * ys, wz = quaternion.w * zs
        let xx = quaternion.x * xs, xy = quaternion.x * ys, xz = quaternion.x * zs
        let yy = quaternion.y * ys, yz = quaternion.y * zs, zz = quaternion.z * zs
        return nativeRows(
            1 - (yy + zz), xy - wz, xz + wy,
            xy + wz, 1 - (xx + zz), yz - wx,
            xz - wy, yz + wx, 1 - (xx + yy)
        )
    }

    /// `Basis::get_euler`.
    ///
    /// - Parameters:
    ///   - order: an `EulerOrder` value: 0 `XYZ`, 1 `XZY`, 2 `YXZ`, 3 `YZX`, 4 `ZXY` or 5 `ZYX`.
    @inlinable
    func nativeGetEuler(order: Int64) -> Vector3 {
        // This epsilon value results in angles within a +/- 0.04 degree range being simplified/truncated.
        // Based on testing, this is the largest the epsilon can be without the angle truncation becoming
        // visually noticeable.
        let epsilon: Float = 0.00000025

        // `Math::PI / 2.0f` and `Math::PI * 0.5f` are computed in double, then stored as real_t.
        let halfPi = Float(Double.pi / 2.0)

        let m00 = x.x, m01 = x.y, m02 = x.z
        let m10 = y.x, m11 = y.y, m12 = y.z
        let m20 = z.x, m21 = z.y, m22 = z.z

        switch order {
        case 0: // EulerOrder::XYZ
            // Euler angles in XYZ convention.
            // See https://en.wikipedia.org/wiki/Euler_angles#Rotation_matrix
            //
            // rot =  cy*cz          -cy*sz           sy
            //        cz*sx*sy+cx*sz  cx*cz-sx*sy*sz -cy*sx
            //       -cx*cz*sy+sx*sz  cz*sx+cx*sy*sz  cx*cy

            var euler = Vector3()
            let sy = m02
            if sy < (1 - epsilon) {
                if sy > -(1 - epsilon) {
                    // is this a pure Y rotation?
                    if m10 == 0 && m01 == 0 && m12 == 0 && m21 == 0 && m11 == 1 {
                        // return the simplest form (human friendlier in editor and scripts)
                        euler.x = 0
                        euler.y = _atan2(m02, m00)
                        euler.z = 0
                    } else {
                        euler.x = _atan2(-m12, m22)
                        euler.y = GodotMath.asin(sy)
                        euler.z = _atan2(-m01, m00)
                    }
                } else {
                    euler.x = _atan2(m21, m11)
                    euler.y = -halfPi
                    euler.z = 0
                }
            } else {
                euler.x = _atan2(m21, m11)
                euler.y = halfPi
                euler.z = 0
            }
            return euler

        case 1: // EulerOrder::XZY
            // Euler angles in XZY convention.
            // See https://en.wikipedia.org/wiki/Euler_angles#Rotation_matrix
            //
            // rot =  cz*cy             -sz             cz*sy
            //        sx*sy+cx*cy*sz    cx*cz           cx*sz*sy-cy*sx
            //        cy*sx*sz          cz*sx           cx*cy+sx*sz*sy

            var euler = Vector3()
            let sz = m01
            if sz < (1 - epsilon) {
                if sz > -(1 - epsilon) {
                    euler.x = _atan2(m21, m11)
                    euler.y = _atan2(m02, m00)
                    euler.z = GodotMath.asin(-sz)
                } else {
                    // It's -1
                    euler.x = -_atan2(m12, m22)
                    euler.y = 0
                    euler.z = halfPi
                }
            } else {
                // It's 1
                euler.x = -_atan2(m12, m22)
                euler.y = 0
                euler.z = -halfPi
            }
            return euler

        case 2: // EulerOrder::YXZ
            // Euler angles in YXZ convention.
            // See https://en.wikipedia.org/wiki/Euler_angles#Rotation_matrix
            //
            // rot =  cy*cz+sy*sx*sz    cz*sy*sx-cy*sz        cx*sy
            //        cx*sz             cx*cz                 -sx
            //        cy*sx*sz-cz*sy    cy*cz*sx+sy*sz        cy*cx

            var euler = Vector3()

            if m12 < (1 - epsilon) {
                if m12 > -(1 - epsilon) {
                    // is this a pure X rotation?
                    if m10 == 0 && m01 == 0 && m02 == 0 && m20 == 0 && m00 == 1 {
                        // return the simplest form (human friendlier in editor and scripts)
                        euler.x = _atan2(-m12, m11)
                        euler.y = 0
                        euler.z = 0
                    } else {
                        // Godot calls std::asin here, without Math::asin's clamping; m12 is in range.
                        euler.x = _asin(-m12)
                        euler.y = _atan2(m02, m22)
                        euler.z = _atan2(m10, m11)
                    }
                } else { // m12 == -1
                    euler.x = halfPi
                    euler.y = _atan2(m01, m00)
                    euler.z = 0
                }
            } else { // m12 == 1
                euler.x = -halfPi
                euler.y = -_atan2(m01, m00)
                euler.z = 0
            }

            return euler

        case 3: // EulerOrder::YZX
            // Euler angles in YZX convention.
            // See https://en.wikipedia.org/wiki/Euler_angles#Rotation_matrix
            //
            // rot =  cy*cz             sy*sx-cy*cx*sz     cx*sy+cy*sz*sx
            //        sz                cz*cx              -cz*sx
            //        -cz*sy            cy*sx+cx*sy*sz     cy*cx-sy*sz*sx

            var euler = Vector3()
            let sz = m10
            if sz < (1 - epsilon) {
                if sz > -(1 - epsilon) {
                    euler.x = _atan2(-m12, m11)
                    euler.y = _atan2(-m20, m00)
                    euler.z = GodotMath.asin(sz)
                } else {
                    // It's -1
                    euler.x = _atan2(m21, m22)
                    euler.y = 0
                    euler.z = -halfPi
                }
            } else {
                // It's 1
                euler.x = _atan2(m21, m22)
                euler.y = 0
                euler.z = halfPi
            }
            return euler

        case 4: // EulerOrder::ZXY
            // Euler angles in ZXY convention.
            // See https://en.wikipedia.org/wiki/Euler_angles#Rotation_matrix
            //
            // rot =  cz*cy-sz*sx*sy    -cx*sz                cz*sy+cy*sz*sx
            //        cy*sz+cz*sx*sy    cz*cx                 sz*sy-cz*cy*sx
            //        -cx*sy            sx                    cx*cy
            var euler = Vector3()
            let sx = m21
            if sx < (1 - epsilon) {
                if sx > -(1 - epsilon) {
                    euler.x = GodotMath.asin(sx)
                    euler.y = _atan2(-m20, m22)
                    euler.z = _atan2(-m01, m11)
                } else {
                    // It's -1
                    euler.x = -halfPi
                    euler.y = _atan2(m02, m00)
                    euler.z = 0
                }
            } else {
                // It's 1
                euler.x = halfPi
                euler.y = _atan2(m02, m00)
                euler.z = 0
            }
            return euler

        case 5: // EulerOrder::ZYX
            // Euler angles in ZYX convention.
            // See https://en.wikipedia.org/wiki/Euler_angles#Rotation_matrix
            //
            // rot =  cz*cy             cz*sy*sx-cx*sz        sz*sx+cz*cx*cy
            //        cy*sz             cz*cx+sz*sy*sx        cx*sz*sy-cz*sx
            //        -sy               cy*sx                 cy*cx
            var euler = Vector3()
            let sy = m20
            if sy < (1 - epsilon) {
                if sy > -(1 - epsilon) {
                    euler.x = _atan2(m21, m22)
                    euler.y = GodotMath.asin(-sy)
                    euler.z = _atan2(m10, m00)
                } else {
                    // It's -1
                    euler.x = 0
                    euler.y = halfPi
                    euler.z = -_atan2(m01, m11)
                }
            } else {
                // It's 1
                euler.x = 0
                euler.y = -halfPi
                euler.z = -_atan2(m01, m11)
            }
            return euler

        default:
            reportBuiltinMathFailure(returning: "Vector3()", message: "Invalid parameter for get_euler(order)")
            return Vector3()
        }
    }
}

#endif
