//
//  Transform3D+NativeMath.swift
//  SwiftGodot
//
//  Swift ports of Godot's `Transform3D` math, used by the custom builtin implementations.
//
//  Ported from Godot 4.7-stable:
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/transform_3d.h
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/transform_3d.cpp
//

#if CUSTOM_BUILTIN_IMPLEMENTATIONS

extension Transform3D {
    /// `Transform3D::xform(const Vector3 &)`, which `Transform3D * Vector3` calls.
    @inlinable @inline(__always)
    func nativeXform(_ v: Vector3) -> Vector3 {
        return Vector3(
            x: basis.x.nativeDot(v) + origin.x,
            y: basis.y.nativeDot(v) + origin.y,
            z: basis.z.nativeDot(v) + origin.z
        )
    }

    /// `Transform3D::operator*(const Transform3D &)`.
    @inlinable @inline(__always)
    func nativeMultiplied(_ transform: Transform3D) -> Transform3D {
        var t = self
        t.origin = nativeXform(transform.origin)
        t.basis = basis.nativeMultiplied(transform.basis)
        return t
    }

    /// `Transform3D::affine_inverse`.
    @inlinable @inline(__always)
    func nativeAffineInverse() -> Transform3D {
        var ret = self
        ret.basis.nativeInvert()
        ret.origin = ret.basis.nativeXform(Vector3(x: -origin.x, y: -origin.y, z: -origin.z))
        return ret
    }
}

#endif
