//
//  GodotMath.swift
//  SwiftGodot
//
//  Swift ports of the parts of Godot's `core/math/math_defs.h` and
//  `core/math/math_funcs.h` that the custom builtin implementations use.
//
//  The custom builtin implementations (see `customBuiltinMethodImplementations`
//  and its sibling tables in the generator's `BuiltinGen.swift`) follow Godot's
//  code expression by expression, in `real_t` (`Float`) arithmetic, so that they
//  return what the engine call they replace would return.
//
//  Ported from Godot 4.7-stable:
//  https://github.com/godotengine/godot/blob/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88/core/math/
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

@usableFromInline
enum GodotMath {
    /// `CMP_EPSILON`, a `double` in Godot. Some code compares a `real_t` with it directly, which promotes the
    /// `real_t` to `double`; use this constant there.
    @inlinable
    static var cmpEpsilon: Double { 0.00001 }

    /// `(real_t)CMP_EPSILON`.
    @inlinable
    static var cmpEpsilonReal: Float { Float(cmpEpsilon) }

    /// `(real_t)UNIT_EPSILON` (Godot builds without `PRECISE_MATH_CHECKS`).
    @inlinable
    static var unitEpsilon: Float { 0.001 }

    /// `(float)Math::PI`.
    ///
    /// Not `Float.pi`, which Swift rounds toward zero rather than to the nearest `Float`.
    @inlinable
    static var pi: Float { Float(Double.pi) }

    /// `Math::acos(float)`, which clamps its argument.
    @inlinable @inline(__always)
    static func acos(_ x: Float) -> Float {
        return x < -1 ? pi : (x > 1 ? 0 : _acos(x))
    }

    /// `Math::asin(float)`, which clamps its argument.
    @inlinable @inline(__always)
    static func asin(_ x: Float) -> Float {
        return x < -1 ? (-pi / 2) : (x > 1 ? (pi / 2) : _asin(x))
    }

    /// `Math::is_equal_approx(float, float, float)`.
    @inlinable @inline(__always)
    static func isEqualApprox(_ left: Float, _ right: Float, tolerance: Float) -> Bool {
        // Check for exact equality first, required to handle "infinity" values.
        if left == right {
            return true
        }
        return abs(left - right) < tolerance
    }

    /// `Math::is_equal_approx(float, float)`.
    @inlinable @inline(__always)
    static func isEqualApprox(_ left: Float, _ right: Float) -> Bool {
        // Check for exact equality first, required to handle "infinity" values.
        if left == right {
            return true
        }
        var tolerance = cmpEpsilonReal * abs(left)
        if tolerance < cmpEpsilonReal {
            tolerance = cmpEpsilonReal
        }
        return abs(left - right) < tolerance
    }

    /// `Math::is_zero_approx(float)`.
    @inlinable @inline(__always)
    static func isZeroApprox(_ value: Float) -> Bool {
        return abs(value) < cmpEpsilonReal
    }
}

// The C library's single-precision functions, under names that don't clash with `GodotMath`'s.
//
// These call the `f` functions by name. On Windows, `ucrt` has no `Float` overloads of `sin`, `atan2` and the others.
@inlinable @inline(__always) func _acos(_ x: Float) -> Float { acosf(x) }
@inlinable @inline(__always) func _asin(_ x: Float) -> Float { asinf(x) }
@inlinable @inline(__always) func _sin(_ x: Float) -> Float { sinf(x) }
@inlinable @inline(__always) func _cos(_ x: Float) -> Float { cosf(x) }
@inlinable @inline(__always) func _atan2(_ y: Float, _ x: Float) -> Float { atan2f(y, x) }

// MARK: - Godot's error macros

/// Reports an error the way Godot's `ERR_FAIL_COND_V_MSG` and `ERR_FAIL_COND_MSG` do.
///
/// The ports call this where Godot checks its input, with the condition and returned value spelled as in Godot's
/// source. This ensures that the message matches the engine's. Checks that Godot only makes under `MATH_CHECKS` (debug and editor
/// builds) are wrapped in `#if DEBUG` by the caller.
///
/// - Note: `DEBUG` comes from the Swift build configuration, but `MATH_CHECKS` comes from the Godot build. The two
///   can disagree. A release build of SwiftGodot (the prebuilt XCFramework, for example) makes no checks, also in
///   the editor: bad input gives no error, and the result is computed from the input as it is. A debug build of
///   SwiftGodot makes the checks and returns the fallback values, also with a release export template.
@usableFromInline @inline(never)
func reportBuiltinMathError(condition: String, returning: String? = nil, message: String? = nil, function: String = #function, file: String = #fileID, line: Int32 = #line) {
    var description = "Condition \"\(condition)\" is true."
    if let returning {
        description += " Returning: \(returning)"
    }
    gprintError(description, message: message, function: function, file: file, line: line, editorNotify: false)
}

/// Reports an error the way Godot's `ERR_FAIL_V_MSG` does.
@usableFromInline @inline(never)
func reportBuiltinMathFailure(returning: String, message: String, function: String = #function, file: String = #fileID, line: Int32 = #line) {
    gprintError("Method/function failed. Returning: \(returning)", message: message, function: function, file: file, line: line, editorNotify: false)
}

/// Reports a warning the way Godot's `WARN_PRINT` does.
@usableFromInline @inline(never)
func reportBuiltinMathWarning(_ message: String, function: String = #function, file: String = #fileID, line: Int32 = #line) {
    gprintWarning(message, function: function, file: file, line: line, editorNotify: false)
}

extension Vector3 {
    /// The vector as Godot's `operator String()` formats it. Used for error messages.
    @usableFromInline
    var mathDescription: String {
        return "(\(x), \(y), \(z))"
    }
}

extension Quaternion {
    /// The quaternion as Godot's `operator String()` formats it. Used for error messages.
    @usableFromInline
    var mathDescription: String {
        return "(\(x), \(y), \(z), \(w))"
    }
}

extension Basis {
    /// The basis as Godot's `operator String()` formats it (by columns). Used for error messages.
    @usableFromInline
    var mathDescription: String {
        return "[X: \(nativeColumn(0).mathDescription), Y: \(nativeColumn(1).mathDescription), Z: \(nativeColumn(2).mathDescription)]"
    }
}

#endif
