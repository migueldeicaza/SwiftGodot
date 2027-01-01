//
//  Printer.swift
//  Generator
//
//  Created by Miguel de Icaza on 4/19/23.
//

import Foundation

class Printer {
    let name: String
    // Where we accumulate our output for the p/b routines
    var result = ""
    var indentStr = ""  // The current indentation string, based on `indent`
    let addPreamble: Bool
    var indent = 0 {
        didSet {
            indentStr = String(repeating: "    ", count: indent)
        }
    }

    fileprivate init(name: String, addPreamble: Bool) {
        self.name = name
        self.addPreamble = addPreamble
    }
    
    /// Local printer that is not intended to be written into the file
    init() {
        name = ""
        addPreamble = false
    }

    fileprivate static let basePreamble =
        """
        // This file is auto-generated, do not edit.
        import GDExtension

        #if CUSTOM_BUILTIN_IMPLEMENTATIONS
        #if canImport(Darwin)
        import Darwin
        #elseif os(Windows)
        import CRT
        import WinSDK
        #elseif canImport(Android)
        import Android
        #elseif canImport(Glibc)
        import Glibc
        #elseif canImport(Musl)
        import Musl
        #elseif canImport(WASILibc)
        import WASILibc
        #else
        #error("Unable to identify your C library.")
        #endif
        #endif



        """

    fileprivate static var preambleText: String {
        guard !additionalPreamble.isEmpty else {
            return basePreamble
        }

        if additionalPreamble.hasSuffix("\n\n") {
            return basePreamble + additionalPreamble
        } else if additionalPreamble.hasSuffix("\n") {
            return basePreamble + additionalPreamble + "\n"
        } else {
            return basePreamble + additionalPreamble + "\n\n"
        }
    }

    // Prints the string, indenting any newlines with the current indentation
    func p (_ str: String) {
        for x in str.split(separator: "\n", omittingEmptySubsequences: false) {
            print("\(indentStr)\(x)", to: &result)
        }
    }

    func `if`(_ `if`: String, then: () -> (), else: () -> ()) {
        p ("if \(`if`) {")
        indent += 1
        then()
        indent -= 1
        p ("} else {")
        indent += 1
        `else`()
        indent -= 1
        p ("}")
    }

    /// Prints a static property definition.
    /// If `isStored` it's kept as a `static let value: Something = block()`
    /// Otherwise it's a computed property: `static var value: Something { block() }`
    /// Xogot should set `neverCacheProcs` to `true` and it will enforce usage of computed properties
    func staticProperty(visibility: String = "", isStored: Bool, name: String, type: String, block: () -> ()) {
        var visibility = visibility
        if !visibility.isEmpty {
            visibility = "\(visibility) "
        }
        
        if noStaticCaches && isStored && staticCachesOnMacOS {
            p("#if os(macOS)")
            b("\(visibility)static let \(name): \(type) =", suffix: "()", block: block)
            p("#else")
            b("\(visibility)static var \(name): \(type)", suffix: "", block: block)
            p("#endif")
        } else if noStaticCaches || !isStored {
            b("\(visibility)static var \(name): \(type)", suffix: "", block: block)
        } else {
            b("\(visibility)static let \(name): \(type) =", suffix: "()", block: block)
        }
    }

    /// Prints a static property whose value is a single expression, without a closure for the stored form.
    /// See the other overload for the meaning of `isStored`.
    ///
    /// Hosts that restart Godot or run several instances need the computed form (`static var`): it evaluates
    /// `expression` on each access, so it always asks the current `gi`. Never store the value in that mode.
    func staticProperty(visibility: String = "", isStored: Bool, name: String, type: String, expression: String) {
        let prefix = visibility.isEmpty ? "" : "\(visibility) "
        let stored = "\(prefix)static let \(name): \(type) = \(expression)"
        let computed = "\(prefix)static var \(name): \(type) { \(expression) }"

        if noStaticCaches && isStored && staticCachesOnMacOS {
            p("#if os(macOS)")
            p(stored)
            p("#else")
            p(computed)
            p("#endif")
        } else if noStaticCaches || !isStored {
            p(computed)
        } else {
            p(stored)
        }
    }

    // Prints a block, automatically indents the code in the closure
    func b(_ str: String, arg: String? = nil, suffix: String = "", block: () -> ()) {
        p (str + " {" + (arg ?? ""))
        indent += 1
        let saved = indent
        block()
        if indent != saved {
            print("Indentation out of sync, the nested block messed with indentation")
        }
        indent -= 1
        p ("}\(suffix)")
    }

    func callAsFunction(_ str: String) {
        p (str)
    }

    func callAsFunction(_ str: String, arg: String? = nil, suffix: String = "", block: () -> ()) {
        b(str, arg: arg, suffix: suffix, block: block)
    }

    func save(_ file: String) {        
        let output = (addPreamble ? Self.preambleText : "") + result

        let existing = try? String(contentsOfFile: file)
        if existing != output {
            try! output.write(toFile: file, atomically: false, encoding: .utf8)
        }
    }
}

actor PrinterFactory {
    static let shared = PrinterFactory()

    private var printers: [Printer] = []

    func initPrinter(_ name: String, withPreamble: Bool) -> Printer {
        let printer = Printer(name: name, addPreamble: withPreamble)
        printers.append(printer)
        return printer
    }

    func save(_ file: String) {
        let combined = printers.sorted(by: { $0.name < $1.name }).map ({ $0.result }).joined(separator: "\n")
        let output = Printer.preambleText + combined

        let existing = try? String(contentsOf: URL(fileURLWithPath: file), encoding: .utf8)
        if existing != output {
            try! output.write(toFile: file, atomically: false, encoding: .utf8)
        }
    }

    func saveMultiplexed(_ root: String) {
        // Only emit printers that belong to this target. The `core-defs` and
        // `utility` printers are registered with the factory unconditionally (for
        // their registration side-effects, e.g. global enum metadata), so without
        // this filter the combined output would duplicate the builtins/core-defs
        // that already live in a dependency module (e.g. SwiftGodotRuntime),
        // producing ambiguous symbols like `Variant.GType`. The non-combined path
        // achieves the same exclusion by only compiling the files listed for the
        // target, so this keeps both paths in sync.
        let included = printers.filter { shouldGenerateClass($0.name) || shouldGenerateBuiltin($0.name) }
        for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" {
            let combined =
                included
                .filter({ $0.name.uppercased().first == letter })
                .sorted(by: { $0.name < $1.name })
                .map ({ $0.result })
                .joined(separator: "\n")
            let output = Printer.preambleText + combined

            let url: URL
            if #available(iOS 17.0, *) {
                url = URL(fileURLWithPath: root).appending(path: "SwiftGodot\(letter).swift")
            } else {
                url = URL(fileURLWithPath: "\(root)/SwiftGodot\(letter).swift)")
            }
            let existing = try? String(contentsOf: url, encoding: .utf8)
            if existing != output {
                try? output.write(to: url, atomically: false, encoding: .utf8)
            }
        }
    }

}
