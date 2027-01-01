//
//  MacroGodotPropertyPropInfo.swift
//  SwiftGodot
//
//  Created by Elijah Semyonov on 10/04/2025.
//

/// Internal API. Variant.
@inline(__always)
@inlinable
public func _propInfo<Root>(
    at keyPath: KeyPath<Root, Variant>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo {
    return Variant._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Internal API. Optional Variant.
@inline(__always)
@inlinable
public func _propInfo<Root>(
    at keyPath: KeyPath<Root, Variant?>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo {
    return Variant._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Internal API. VariantConvertible user type.
@inline(__always)
@inlinable
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: VariantConvertible {
    return Variant._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Internal API. Optional VariantConvertible user type.
@inline(__always)
@inlinable
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T?>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: VariantConvertible {
    return Variant._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Internal API. Builtin type.
@inline(__always)
@inlinable
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: _GodotBridgeableBuiltin {
    return T._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Makes the hint for one element type of an exported container, in the `type/hint:hintString` format.
///
/// Use this string with ``PropertyHint/typeString``, as GDScript does for exported typed arrays and
/// dictionaries. Godot reads this format only with that hint. With ``PropertyHint/arrayType`` or
/// ``PropertyHint/dictionaryType``, `PackedScene` does not change the nodes in the container to
/// `NodePath` values, and the saved scene loses the references.
func makeContainerElementHint<Element>(_ type: Element.Type) -> String where Element: _GodotContainerTypingParameter {
    let vt = Element._variantType

    switch Element._variantType {
    case .object:
        let className = Element._className
        let engineClassName = (Element._NonOptionalType.self as? Object.Type)?.godotClassName ?? className
        if ClassDB.isParentClass(engineClassName, inherits: "Node") {
            return "\(vt.rawValue)/\(PropertyHint.nodeType.rawValue):\(className)"
        }
        if ClassDB.isParentClass(engineClassName, inherits: "Resource") {
            return "\(vt.rawValue)/\(PropertyHint.resourceType.rawValue):\(className)"
        }
        fallthrough
    default:
        // TODO: I would need to determine what kind of
        // thing the Element is: StringName or String could
        // use their own encodings.
        return "\(vt.rawValue):"
    }
}
/// Internal API. TypedArray of nullable (usually objects)
public func _propInfo<Root, Element>(
    at keyPath: KeyPath<Root, TypedArray<Element?>>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where Element: _GodotContainerTypingParameter {
    return TypedArray<Element?>._propInfo(
        name: name,
        hint: userHint ?? .typeString,
        hintStr: userHintStr ?? makeContainerElementHint(Element.self),
        usage: userUsage
    ).withAccessorHint(from: TypedArray<Element?>._returnValuePropInfo)
}

/// Internal API. TypedArray non-nullablemake
public func _propInfo<Root, Element>(
    at keyPath: KeyPath<Root, TypedArray<Element>>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where Element: _GodotContainerTypingParameter {
    return TypedArray<Element>._propInfo(
        name: name,
        hint: userHint ?? .typeString,
        hintStr: userHintStr ?? makeContainerElementHint(Element.self),
        usage: userUsage
    ).withAccessorHint(from: TypedArray<Element>._returnValuePropInfo)
}

/// Internal API. TypedDictionary.
public func _propInfo<Root, Key, Value>(
    at keyPath: KeyPath<Root, TypedDictionary<Key, Value>>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where Key: _GodotContainerTypingParameter, Value: _GodotContainerTypingParameter {
    // `TypedDictionary<Variant?, Variant?>` is a plain `Dictionary`, it has no element types to describe.
    let isUntyped = Key._variantType == .nil && Value._variantType == .nil
    let elementHints = isUntyped ? nil : "\(makeContainerElementHint(Key.self));\(makeContainerElementHint(Value.self))"
    return TypedDictionary<Key, Value>._propInfo(
        name: name,
        hint: userHint ?? (isUntyped ? nil : .typeString),
        hintStr: userHintStr ?? elementHints,
        usage: userUsage
    ).withAccessorHint(from: TypedDictionary<Key, Value>._returnValuePropInfo)
}

/// Internal API. Optional Builtin type. Facaded as Godot Variant, because Godot builtin types can't be nil, unlike objects.
@inline(__always)
@inlinable

public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T?>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: _GodotBridgeableBuiltin {
    return Variant._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Internal API. Object.
@inline(__always)
@inlinable
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: Object {
    if ClassDB.isParentClass(T.godotClassName, inherits: "Node") {
        var hint = userHint
        var hintStr = userHintStr

        if hint == nil && hintStr == nil {
            hint = .nodeType
            hintStr = T._builtinOrClassName
        }
        return PropInfo(
            propertyType: T._variantType,
            propertyName: StringName(name),
            className: StringName(T._builtinOrClassName ?? ""),
            hint: hint ?? .none,
            hintStr: hintStr.map { GString($0) } ?? GString(),
            usage: userUsage ?? .default
        )
    } else {
        return T._propInfo(
            name: name,
            hint: userHint,
            hintStr: userHintStr,
            usage: userUsage
        )
    }
}

/// Internal API. Optional Object.
@inline(__always)
@inlinable
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T?>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: Object {
    if ClassDB.isParentClass(T.godotClassName, inherits: "Node") {
        var hint = userHint
        var hintStr = userHintStr

        if hint == nil && hintStr == nil {
            hint = .nodeType
            hintStr = T._builtinOrClassName
        }
        return PropInfo(
            propertyType: T._variantType,
            propertyName: StringName(name),
            className: StringName(T._builtinOrClassName ?? ""),
            hint: hint ?? .none,
            hintStr: hintStr.map { GString($0) } ?? GString(),
            usage: userUsage ?? .default
        )
    }
    return T._propInfo(
        name: name,
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage
    )
}

/// Internal API. Closure.
@inline(__always)
@inlinable
public func _propInfo<Root, each Argument: VariantConvertible, Result: VariantConvertible>(
    at keyPath: KeyPath<Root, (repeat each Argument) -> Result>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo {
    Callable._propInfo(name: name, hint: userHint, hintStr: userHintStr, usage: userUsage)
}

@inline(__always)
@usableFromInline
func enumCasesHintStr<T>(_ type: T.Type = T.self) -> String
where T: RawRepresentable, T: CaseIterable, T.RawValue: BinaryInteger {
    type
        .allCases
        .map {
            "\($0):\($0.rawValue)"
        }
        .joined(separator: ",")
}

@inline(__always)
@usableFromInline
func enumClassInfoName<T>(_ type: T.Type = T.self) -> StringName {
    let components = String(reflecting: type).split(separator: ".")
    if components.count >= 3 {
        return StringName("\(components[components.count - 2]).\(components[components.count - 1])")
    }
    if let enumName = components.last {
        return StringName(String(enumName))
    }
    else {
        return StringName(String(describing: type))
    }
}

/// Internal API.  CaseIterable enum with BinaryInteger RawValue.
@inline(__always)
@inlinable
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo where T: RawRepresentable, T: CaseIterable, T.RawValue: BinaryInteger {
    var userHint = userHint
    var userHintStr = userHintStr

    if userHint == nil && userHintStr == nil {
        // QoL add it automatically
        userHint = .enum
        userHintStr = enumCasesHintStr(T.self)
    }
    
    return _propInfoDefault(
        propertyType: .int,
        name: name,
        className: enumClassInfoName(T.self),
        hint: userHint,
        hintStr: userHintStr,
        usage: userUsage ?? [.default, .classIsEnum]
    )
}

@available(*, unavailable, message: "Type is not supported for @Export")
@_disfavoredOverload
public func _propInfo<Root, T>(
    at keyPath: KeyPath<Root, T>,
    name: String,
    userHint: PropertyHint? = nil,
    userHintStr: String? = nil,
    userUsage: PropertyUsageFlags? = nil
) -> PropInfo {
    fatalError("Unreachable")
}
