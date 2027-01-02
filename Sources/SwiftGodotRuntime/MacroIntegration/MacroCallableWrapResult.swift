//
//  MacroCallableWrapResult.swift
//  SwiftGodot
//
//  Created by Elijah Semyonov on 11/04/2025.
//

/// Internal API. VariantConvertible.
@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T) -> FastVariant? where T: VariantConvertible {
    value.toFastVariant()
}

/// Internal API. VariantConvertible?.
@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T?) -> FastVariant? where T: VariantConvertible {
    value.toFastVariant()
}

@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T) -> FastVariant? where T: RawRepresentable, T.RawValue == Int {
    value.toFastVariant()
}

@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T) -> FastVariant? where T: RawRepresentable, T.RawValue == Int64 {
    value.toFastVariant()
}

/// Internal API. Godot enum.
///
/// Godot enums are both `VariantConvertible` (through `_GodotBridgeableEnum`) and `RawRepresentable`, so they match the
/// overloads equally well. This more specific overload resolves the ambiguity.
@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T) -> FastVariant? where T: _GodotBridgeableEnum {
    value.toFastVariant()
}

/// Internal API. Object.
@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T) -> FastVariant? where T: Object {
    value.toFastVariant()
}

/// Internal API. Object?.
@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: T?) -> FastVariant? where T: Object {
    value.toFastVariant()
}

/// Internal API. Variant
@inline(__always)
@inlinable
public func _wrapCallableResult(_ value: Variant) -> FastVariant? {
    return value.toFastVariant()
}

/// Internal API. Variant?
@inline(__always)
@inlinable
public func _wrapCallableResult(_ value: Variant?) -> FastVariant? {
    return value.toFastVariant()
}

/// Internal API. [Object]. It's the only case where non-optional object array can be used.
@inline(__always)
@inlinable
public func _wrapCallableResult<T>(_ value: [T]) -> FastVariant? where T: Object {
    (value as [T?]).toFastVariant()
}

/// Internal API. Void.
@inline(__always)
@inlinable
public func _wrapCallableResult(_ value: Void) -> FastVariant? {
    return nil
}

@available(*, unavailable, message: "Type cannot be returned from @Callable")
@_disfavoredOverload
public func _wrapCallableResult<T>(_ value: T?) -> FastVariant? {
    fatalError("Unreachable")
}

/// Internal API. Wraps a `@Callable` parameter's default value into a `Variant?` suitable for
/// method registration. A `nil` result represents a Godot `nil` default argument.
@inline(__always)
@inlinable
public func _wrapDefaultArgument(_ value: consuming FastVariant?) -> Variant? {
    Variant(takingOver: value)
}
