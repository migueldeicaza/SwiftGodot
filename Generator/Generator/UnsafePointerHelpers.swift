import SwiftSyntax
import SwiftSyntaxBuilder

/// Generate methods to help marshaling arguments to Godot while keeping things civil and on stack
func generateUnsafePointerHelpers(_ p: Printer) {
    let maxNestingDepth = 16
    
    for i in 1..<maxNestingDepth {
        generateUnsafeRawPointersN(p, pointerCount: i)
        generateWithUnsafeArguments(p, count: i)
    }
    p("""
    /// Looks up a method bind, or stops with a message that names the method.
    @_spi(SwiftGodotRuntimePrivate) @inline(never)
    public func swiftGodotMethodBind(_ className: StringName, _ method: StaticString, _ hash: Int64) -> GDExtensionMethodBindPtr {
        // `&` keeps `methodName` alive during the call; reading `content` by value would not.
        var methodName = FastStringName(method)
        return withUnsafePointer(to: className.content) { classPtr in
            withUnsafePointer(to: &methodName.content) { mnamePtr in
                guard let bind = gi.classdb_get_method_bind(classPtr, mnamePtr, hash) else {
                    fatalError("SwiftGodot: \\(className).\\(method) is not available in the running Godot (these bindings were generated for Godot \(apiVersionString))")
                }
                return bind
            }
        }
    }
    """)
}

/// Generate a struct that serves as a stack storage for multiple pointers, so that a pointer to it can be passed to Godot as `pargs` parameter.
///
/// ```swift
/// struct UnsafeRawPointersN3 {
///     let p0: UnsafeRawPointer?
///     let p1: UnsafeRawPointer?
///     let p2: UnsafeRawPointer?
/// }
/// ```
private func generateUnsafeRawPointersN(_ p: Printer, pointerCount count: Int) {
    p("@_spi(SwiftGodotRuntimePrivate) public struct UnsafeRawPointersN\(count)") {
        for i in 0..<count {
            p("let p\(i): UnsafeRawPointer?")
        }
    }
    
    p("extension UnsafeRawPointersN\(count)") {
        let args = (0..<count)
            .map {
                "_ p\($0): UnsafeRawPointer?"
            }
            .joined(separator: ", ")
        
        p("@_spi(SwiftGodotRuntimePrivate) public init(\(args))") {
            for i in 0..<count {
                p("self.p\(i) = p\(i)")
            }
        }
    }
}

/// Generates the helper that puts `count` arguments on the stack and passes Godot a pointer to their addresses.
private func generateWithUnsafeArguments(_ p: Printer, count: Int) {
    let r = 0..<count
    p("@_spi(SwiftGodotRuntimePrivate) @_alwaysEmitIntoClient @inline(__always)")
    p("public func withUnsafeArguments<\(r.map { "A\($0)" }.joined(separator: ", "))>(\(r.map { "_ a\($0): A\($0)" }.joined(separator: ", ")), _ body: (UnsafePointer<UnsafeRawPointer?>) -> Void)") {
        for i in r { p("withUnsafePointer(to: a\(i)) { p\(i) in") }
        p("withUnsafePointer(to: UnsafeRawPointersN\(count)(\(r.map { "p\($0)" }.joined(separator: ", ")))) { pArgs in")
        p("pArgs.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: \(count)) { body($0) }")
        p(String(repeating: "}", count: count + 1))
    }
}
